import { vi } from 'vitest';
import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import type { SettlementPeriodRow } from '../src/settlement/settlement-lock.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const NICKNAME = 'gau.truc';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
const typeIds: Record<string, string> = {};
const tokens: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const get = (who: string, path: string, query: object) =>
  http()
    .get(path)
    .query(query)
    .set({ Authorization: `Bearer ${tokens[who]}` });
const send = (
  method: 'post' | 'put',
  who: string,
  path: string,
  body: object,
) =>
  http()
    [method](path)
    .send(body)
    .set({ Authorization: `Bearer ${tokens[who]}` });
const periods = async (month: string, code = 'g2j') =>
  (
    (await get('CHU', '/settlements/locks', { month }).expect(200))
      .body as SettlementPeriodRow[]
  ).filter((p) => p.channelCode === code);
const lock = (who: string, from: string, channelCode = 'g2j') =>
  send('post', who, '/settlements/locks', { channelCode, from });
const unlock = (who: string, from: string, reason = 'Kênh báo sai số') =>
  send('post', who, '/settlements/locks/unlock', {
    channelCode: 'g2j',
    from,
    reason,
  });
const lastAudit = async () =>
  (
    await pool.query<{ action: string; details: Record<string, unknown> }>(
      'SELECT action, details FROM audit_log ORDER BY id DESC LIMIT 1',
    )
  ).rows[0];
const stayOf = async (bookingId: string) =>
  (
    await pool.query<{ id: string }>(
      'SELECT id FROM booking_rooms WHERE booking_id = $1',
      [bookingId],
    )
  ).rows[0].id;

const at = (s: string) => new Date(`${s}+07:00`);

interface Stay {
  hotelId?: string;
  channel: string;
  confirmedAt: string;
  from: string;
  to: string;
  end?: 'checked_out' | 'no_show' | 'cancelled';
  /** `null` = chưa biết giá. */
  price?: number | null;
}

/** Khách sạn giảm 10k, kênh bù 20k. Mỗi đơn một phòng riêng. */
async function booking(s: Stay) {
  const hotelId = s.hotelId ?? hotelA;
  const price = s.price === undefined ? 200_000 : s.price;
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, confirmed_at, guest_nickname,
       list_price_vnd, hotel_discount_vnd, channel_discount_vnd)
     VALUES ($1, $2, $3, $4, $5, 10000, 20000) RETURNING id`,
    [hotelId, s.channel, at(s.confirmedAt), NICKNAME, price],
  );
  const bookingId = rows[0].id;
  const { rows: rooms } = await pool.query<{ id: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3) RETURNING id`,
    [hotelId, typeIds[hotelId], `P${randomUUID().slice(0, 8).toUpperCase()}`],
  );
  const { rows: stays } = await pool.query<{ id: string }>(
    `INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
     VALUES ($1, $2, $3, $4, 'hour', $5, $6) RETURNING id`,
    [hotelId, bookingId, typeIds[hotelId], rooms[0].id, at(s.from), at(s.to)],
  );
  const stayId = stays[0].id;
  if (s.end === 'checked_out') {
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE id = $1`,
      [stayId, at(s.from)],
    );
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
      [stayId, at(s.to)],
    );
  } else if (s.end === 'no_show') {
    await pool.query(
      `UPDATE booking_rooms SET status = 'no_show' WHERE id = $1`,
      [stayId],
    );
  } else if (s.end === 'cancelled') {
    // Huỷ ngay sau khi đặt: đúng hạn.
    await pool.query(
      `UPDATE bookings SET status = 'cancelled', cancelled_at = $2 WHERE id = $1`,
      [bookingId, at(s.confirmedAt)],
    );
  }
  return bookingId;
}

/** Đơn đã trả phòng 10:00 ngày `day`, giá 200k. */
const stayed = (day: string, channel = 'g2j', over: Partial<Stay> = {}) =>
  booking({
    channel,
    confirmedAt: `${day}T07:00:00`,
    from: `${day}T09:00:00`,
    to: `${day}T10:00:00`,
    end: 'checked_out',
    ...over,
  });
/** Thêm một phòng trống để giữ chỗ qua API còn chỗ. */
const addRoom = (hotelId = hotelA) =>
  pool.query(
    `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3)`,
    [hotelId, typeIds[hotelId], `N${randomUUID().slice(0, 8).toUpperCase()}`],
  );
/** Thân `POST /bookings` kênh g2j, mỗi cặp giờ vào/ra là một phòng. */
const holdBody = (stays: [string, string][], channelCode = 'g2j') => ({
  channelCode,
  rooms: stays.map(([from, to]) => ({
    roomTypeId: typeIds[hotelA],
    stayType: 'hour',
    startsAt: at(from),
    endsAt: at(to),
  })),
});
const PRICE = {
  listPriceVnd: 300_000,
  hotelDiscountVnd: 0,
  channelDiscountVnd: 0,
};
const cash = (over: object = {}) => ({
  requestId: randomUUID(),
  kind: 'booking',
  method: 'cash',
  amountVnd: 50_000,
  ...over,
});

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hasher = new PasswordHasher({ logN: 10 });
  const passwordHash = await hasher.hash(PASSWORD);
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA'), ('B', 'KSB') RETURNING id`,
  );
  [hotelA, hotelB] = rows.map((r) => r.id);
  for (const hotelId of [hotelA, hotelB]) {
    const types = await pool.query<{ id: string }>(
      `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard')
       RETURNING id`,
      [hotelId],
    );
    typeIds[hotelId] = types.rows[0].id;
    await pool.query(
      `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, commission_bps,
         service_fee_vnd, settlement_cycle, free_cancel_minutes)
       VALUES ($1, 'g2j', '2026-01-01', 1620, 3000, 'semi_monthly', 0)`,
      [hotelId],
    );
  }

  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();

  const staff: [string, string, string, StaffRole][] = [
    ['CHU', hotelA, 'KSA', 'owner'],
    ['QL', hotelA, 'KSA', 'manager'],
    ['LT', hotelA, 'KSA', 'receptionist'],
    ['KT', hotelA, 'KSA', 'accountant'],
    ['KTB', hotelB, 'KSB', 'accountant'],
  ];
  for (const [code, hotelId, hotelCode, role] of staff) {
    await pool.query(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false)`,
      [hotelId, code, role, passwordHash],
    );
    const response = await http()
      .post('/auth/login')
      .send({ hotelCode, staffCode: code, password: PASSWORD })
      .expect(200);
    tokens[code] = (response.body as { token: string }).token;
  }
});

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('cảnh báo kỳ đã qua', () => {
  const ended = { errorCode: 'settlement_period_ended' };
  const period = {
    endedPeriodFrom: '2026-01-01',
    endedPeriodTo: '2026-01-15',
  };

  it('sửa giá: 409, xác nhận thì ghi và nhật ký có kỳ; không đổi giá thì không hỏi', async () => {
    const id = await stayed('2026-01-15');
    const path = `/bookings/${id}/price`;
    const warned = await send('put', 'QL', path, PRICE).expect(409);
    expect(warned.body).toMatchObject({
      ...ended,
      message: expect.stringContaining('01/01–15/01/2026'),
    });
    await send('put', 'QL', path, {
      ...PRICE,
      confirmEndedPeriod: true,
    }).expect(200);
    expect(await lastAudit()).toMatchObject({
      action: 'booking.price_updated',
      details: { listPriceVndTo: 300_000, ...period },
    });
    const same = await send('put', 'QL', path, PRICE).expect(200);
    expect(same.body).toEqual({ ...PRICE, guestTotalVnd: 300_000 });
  });

  it('thu tiền và hoàn tiền: 409, gửi lại cùng mã kèm xác nhận thì ghi một lần', async () => {
    const id = await stayed('2026-01-12');
    const path = `/bookings/${id}/payments`;
    const body = cash();
    expect(
      (await send('post', 'LT', path, body).expect(409)).body,
    ).toMatchObject(ended);
    const ok = { ...body, confirmEndedPeriod: true };
    const row = (await send('post', 'LT', path, ok).expect(201)).body as {
      id: string;
    };
    expect(await lastAudit()).toMatchObject({
      action: 'payment.recorded',
      details: period,
    });
    // Đã ghi rồi thì gửi lại không hỏi nữa.
    await send('post', 'LT', path, body).expect(201);
    const fix = {
      requestId: randomUUID(),
      correctsId: row.id,
      method: 'cash',
      amountVnd: 10_000,
    };
    await send('post', 'LT', `${path}/corrections`, fix).expect(409);
    await send('post', 'LT', `${path}/corrections`, {
      ...fix,
      confirmEndedPeriod: true,
    }).expect(201);
    expect(await lastAudit()).toMatchObject({
      action: 'payment.corrected',
      details: period,
    });
  });

  it('sửa giờ: 409, kéo đơn sang kỳ khác thì nhật ký có cả hai kỳ', async () => {
    const id = await stayed('2026-01-13', 'g2j', { end: 'no_show' });
    const path = `/booking-rooms/${await stayOf(id)}/amend`;
    const body = { reason: 'Nhập nhầm', endsAt: at('2026-01-16T10:00:00') };
    expect(
      (await send('post', 'LT', path, body).expect(409)).body,
    ).toMatchObject(ended);
    await send('post', 'LT', path, {
      ...body,
      confirmEndedPeriod: true,
    }).expect(200);
    expect(await lastAudit()).toMatchObject({
      action: 'booking.amended',
      details: {
        ...period,
        movedToPeriodFrom: '2026-01-16',
        movedToPeriodTo: '2026-01-31',
      },
    });
  });

  it('sửa giờ: chỉ một trong hai kỳ (trước hoặc sau khi sửa) đã qua cũng hỏi', async () => {
    // Hôm nay theo giờ khách sạn luôn nằm trong kỳ đang chạy.
    const today = new Date(Date.now() + 7 * 3_600_000)
      .toISOString()
      .slice(0, 10);
    const hours = (day: string) => ({
      reason: 'Nhập nhầm ngày',
      startsAt: at(`${day}T09:00:00`),
      endsAt: at(`${day}T10:00:00`),
    });
    for (const [from, to] of [
      ['2026-01-13', today],
      [today, '2026-01-13'],
    ]) {
      const id = await stayed(from, 'g2j', { end: 'no_show' });
      const path = `/booking-rooms/${await stayOf(id)}/amend`;
      expect(
        (await send('post', 'LT', path, hours(to)).expect(409)).body,
      ).toMatchObject(ended);
      const { rows } = await pool.query(
        'SELECT ends_at AS "endsAt" FROM booking_rooms WHERE booking_id = $1',
        [id],
      );
      expect(rows).toEqual([{ endsAt: at(`${from}T10:00:00`) }]);
      await send('post', 'LT', path, {
        ...hours(to),
        confirmEndedPeriod: true,
      }).expect(200);
    }
  });

  it('huỷ đơn đã chốt không đến kèm bên huỷ: hỏi, xác nhận thì nhật ký có kỳ', async () => {
    const id = await stayed('2026-01-14', 'g2j', { end: 'no_show' });
    const path = `/bookings/${id}/cancel`;
    const body = { cancelledBy: 'hotel' };
    expect(
      (await send('post', 'LT', path, body).expect(409)).body,
    ).toMatchObject(ended);
    await send('post', 'LT', path, {
      ...body,
      confirmEndedPeriod: true,
    }).expect(200);
    expect(await lastAudit()).toMatchObject({
      action: 'booking.cancelled',
      details: { cancelledBy: 'hotel', ...period },
    });
  });

  it('nhập đơn lùi giờ vào kỳ đã qua: hỏi, xác nhận thì giữ và nhật ký có kỳ', async () => {
    await addRoom();
    const count = async () =>
      (await pool.query('SELECT 1 FROM bookings WHERE hotel_id = $1', [hotelA]))
        .rowCount;
    const before = await count();
    const body = holdBody([['2026-01-10T09:00:00', '2026-01-10T10:00:00']]);
    const warned = await send('post', 'LT', '/bookings', body).expect(409);
    expect(warned.body).toMatchObject({
      ...ended,
      message: expect.stringContaining('01/01–15/01/2026'),
    });
    // App cũ không hỏi được: thông báo phải nói rõ cách làm.
    expect((warned.body as { message: string }).message).toContain(
      'cập nhật app',
    );
    expect(await count()).toBe(before);

    const held = await send('post', 'LT', '/bookings', {
      ...body,
      confirmEndedPeriod: true,
    }).expect(201);
    expect(await lastAudit()).toMatchObject({
      action: 'booking.held',
      details: { channel: 'g2j', rooms: 1, ...period },
    });
    // Đã xác nhận lúc giữ chỗ: bước xác nhận đơn không hỏi lại.
    const { bookingId } = held.body as { bookingId: string };
    await send('post', 'LT', `/bookings/${bookingId}/confirm`, {}).expect(200);
    // Đơn chưa kết thúc chặn khoá kỳ ở test sau.
    await send('post', 'LT', `/bookings/${bookingId}/cancel`, {}).expect(200);
  });

  it('nhập đơn: kỳ theo giờ ra muộn nhất; kỳ đang chạy và đơn sắp tới không hỏi', async () => {
    await addRoom();
    await addRoom();
    const late = await send(
      'post',
      'LT',
      '/bookings',
      holdBody([
        ['2026-01-14T09:00:00', '2026-01-14T10:00:00'],
        ['2026-01-17T09:00:00', '2026-01-17T10:00:00'],
      ]),
    ).expect(409);
    expect(late.body).toMatchObject({
      ...ended,
      message: expect.stringContaining('16/01–31/01/2026'),
    });
    const soon = Date.now() + 3_600_000;
    await send('post', 'LT', '/bookings', {
      channelCode: 'g2j',
      rooms: [
        {
          roomTypeId: typeIds[hotelA],
          stayType: 'hour',
          startsAt: new Date(soon),
          endsAt: new Date(soon + 3_600_000),
        },
      ],
    }).expect(201);
  });

  it('khách tại quầy và đơn chưa kết thúc: không hỏi', async () => {
    const walkIn = await stayed('2026-01-11', 'walk_in');
    await send('post', 'LT', `/bookings/${walkIn}/payments`, cash()).expect(
      201,
    );
    const open = await stayed('2026-01-14', 'zalo', { end: undefined });
    await send('post', 'LT', `/bookings/${open}/payments`, cash()).expect(201);
  });
});

describe('khoá kỳ', () => {
  const locked = { errorCode: 'settlement_period_locked' };

  it('kế toán, chủ khoá; chỉ chủ mở; khách sạn khác không ảnh hưởng', async () => {
    await stayed('2026-02-10');
    await lock('QL', '2026-02-01').expect(403);
    await lock('LT', '2026-02-01').expect(403);
    await get('LT', '/settlements/locks', { month: '2026-02' }).expect(403);
    expect(await periods('2026-02')).toMatchObject([
      {
        from: '2026-02-01',
        to: '2026-02-15',
        ended: true,
        counted: 1,
        lockedAt: null,
      },
      { from: '2026-02-16', to: '2026-02-28', counted: 0, lockedAt: null },
    ]);
    const done = await lock('KT', '2026-02-01').expect(200);
    expect(done.body).toMatchObject({ to: '2026-02-15', lockedBy: 'KT' });
    expect(await lastAudit()).toMatchObject({
      action: 'settlement.locked',
      details: {
        channel: 'g2j',
        from: '2026-02-01',
        to: '2026-02-15',
        counted: 1,
        missingTerms: 0,
        needsReview: 0,
        // Gốc 190k (giá 200k, khách sạn giảm 10k), hoa hồng 16,2%, khách sạn chưa thu.
        commissionVnd: 30_780,
        channelNetVnd: 159_220,
      },
    });
    // Khoá lại thì giữ nguyên người khoá.
    const again = await lock('CHU', '2026-02-01').expect(200);
    expect(again.body).toMatchObject({ lockedBy: 'KT' });
    const other = await stayed('2026-02-10', 'g2j', { hotelId: hotelB });
    await pool.query(
      'UPDATE bookings SET list_price_vnd = 1000000 WHERE id = $1',
      [other],
    );
    await unlock('KT', '2026-02-01').expect(403);
    await unlock('CHU', '2026-02-01', ' ').expect(400);
    const opened = await unlock('CHU', '2026-02-01').expect(200);
    expect(opened.body).toMatchObject({ lockedAt: null });
    expect(await lastAudit()).toMatchObject({
      action: 'settlement.unlocked',
      details: { reason: 'Kênh báo sai số' },
    });
  });

  it('kênh chưa khai điều khoản: không gộp vào đơn đã tính, khớp báo cáo kênh', async () => {
    await stayed('2026-02-10', 'ez_agoda');
    const [period] = await periods('2026-02', 'ez_agoda');
    expect(period).toMatchObject({
      counted: 0,
      missingTerms: 1,
      needsReview: 0,
      commissionVnd: null,
      channelNetVnd: null,
    });
    const report = await get('CHU', '/settlements/channels', {
      from: period.from,
      to: period.to,
    }).expect(200);
    expect(
      (
        report.body as { channels: { channelCode: string; settled: object }[] }
      ).channels.find((c) => c.channelCode === 'ez_agoda')?.settled,
    ).toMatchObject({ bookings: 0, missingTerms: 1 });
    await lock('KT', period.from, 'ez_agoda').expect(200);
    expect((await lastAudit()).details).toMatchObject({
      counted: 0,
      missingTerms: 1,
    });
    // Khách nhắn tin trả thẳng khách sạn: không có công nợ, không báo thiếu.
    await stayed('2026-02-10', 'facebook');
    expect((await periods('2026-02', 'facebook'))[0]).toMatchObject({
      counted: 1,
      missingTerms: 0,
      channelNetVnd: null,
    });
  });

  it('kênh nhắn tin thêm sau: không báo thiếu điều khoản như Facebook; kênh thường thì báo', async () => {
    await pool.query(
      `INSERT INTO channels (code, name, is_messaging)
       VALUES ('tiktok', 'TikTok', true), ('kenh_thuong', 'Kênh thường', false)`,
    );
    await stayed('2026-04-10', 'tiktok');
    await stayed('2026-04-10', 'kenh_thuong');
    await stayed('2026-04-10', 'facebook');
    const [tiktok] = await periods('2026-04', 'tiktok');
    const [facebook] = await periods('2026-04', 'facebook');
    expect(tiktok).toMatchObject({
      counted: 1,
      missingTerms: 0,
      channelNetVnd: null,
    });
    // Cùng số với Facebook, chỉ khác mã và tên kênh.
    expect({
      ...tiktok,
      channelCode: facebook.channelCode,
      channelName: facebook.channelName,
    }).toEqual(facebook);
    expect((await periods('2026-04', 'kenh_thuong'))[0]).toMatchObject({
      counted: 0,
      missingTerms: 1,
    });
    const report = await get('CHU', '/settlements/channels', {
      from: tiktok.from,
      to: tiktok.to,
    }).expect(200);
    const settled = (code: string) =>
      (
        report.body as {
          channels: { channelCode: string; settled: object | null }[];
        }
      ).channels.find((c) => c.channelCode === code)?.settled;
    expect(settled('tiktok')).toBeNull();
    expect(settled('facebook')).toBeNull();
    expect(settled('kenh_thuong')).toMatchObject({
      bookings: 0,
      missingTerms: 1,
    });
  });

  it('điều khoản nhắn tin hiệu lực sau đó: đơn kỳ trước không thành thiếu điều khoản', async () => {
    await stayed('2026-02-10', 'zalo');
    await pool.query(
      `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, settlement_cycle)
       VALUES ($1, 'zalo', '2026-03-01', 'semi_monthly')`,
      [hotelA],
    );
    expect((await periods('2026-02', 'zalo'))[0]).toMatchObject({
      counted: 1,
      missingTerms: 0,
    });
  });

  it('kỳ khoá chặn mọi cách sửa, kể cả đã xác nhận; mở khoá thì sửa được', async () => {
    const id = await stayed('2026-03-10');
    const late = await stayed('2026-03-20', 'g2j', { end: 'no_show' });
    const zalo = await stayed('2026-03-10', 'zalo');
    const dropped = await stayed('2026-03-11', 'g2j', { end: 'cancelled' });
    await send('post', 'LT', `/bookings/${id}/payments`, {
      ...cash(),
      confirmEndedPeriod: true,
    }).expect(201);
    await lock('KT', '2026-03-01').expect(200);

    const yes = { confirmEndedPeriod: true };
    const calls = [
      send('put', 'CHU', `/bookings/${id}/price`, { ...PRICE, ...yes }),
      send('post', 'CHU', `/bookings/${id}/payments`, { ...cash(), ...yes }),
      send('put', 'CHU', `/bookings/${id}/non-refundable`, {
        nonRefundable: true,
        ...yes,
      }),
      send('post', 'CHU', `/booking-rooms/${await stayOf(id)}/amend`, {
        reason: 'x',
        startsAt: at('2026-03-10T08:00:00'),
        ...yes,
      }),
      // Đơn kỳ sau bị dời vào kỳ khoá.
      send('post', 'CHU', `/booking-rooms/${await stayOf(late)}/amend`, {
        reason: 'x',
        startsAt: at('2026-03-12T09:00:00'),
        endsAt: at('2026-03-12T10:00:00'),
        ...yes,
      }),
    ];
    for (const call of calls) {
      expect((await call.expect(409)).body).toMatchObject(locked);
    }
    // Đổi bên huỷ của đơn đã huỷ cũng đổi số.
    expect(
      (
        await send('put', 'CHU', `/bookings/${dropped}/cancelled-by`, {
          cancelledBy: 'hotel',
          ...yes,
        }).expect(409)
      ).body,
    ).toMatchObject(locked);
    // Kênh khác và kỳ khác không bị khoá theo.
    await send('put', 'CHU', `/bookings/${zalo}/price`, {
      ...PRICE,
      ...yes,
    }).expect(200);
    await send('put', 'CHU', `/bookings/${late}/price`, {
      ...PRICE,
      ...yes,
    }).expect(200);

    await unlock('CHU', '2026-03-01').expect(200);
    await send('put', 'CHU', `/bookings/${id}/price`, {
      ...PRICE,
      ...yes,
    }).expect(200);
  });

  it('database chặn cả đường ghi thẳng: giá, trạng thái, tiền, thêm đơn vào kỳ', async () => {
    const id = await stayed('2026-04-10');
    await lock('KT', '2026-04-01').expect(200);
    const refused = { constraint: 'settlement_period_locked' };
    await expect(
      pool.query('UPDATE bookings SET list_price_vnd = 1000000 WHERE id = $1', [
        id,
      ]),
    ).rejects.toMatchObject(refused);
    await expect(
      pool.query(
        `INSERT INTO payments (hotel_id, booking_id, kind, method, amount_vnd, request_id)
         VALUES ($1, $2, 'extra', 'cash', 1000, $3)`,
        [hotelA, id, randomUUID()],
      ),
    ).rejects.toMatchObject(refused);
    await expect(stayed('2026-04-11')).rejects.toMatchObject(refused);
    await expect(
      pool.query("UPDATE bookings SET channel_code = 'zalo' WHERE id = $1", [
        id,
      ]),
    ).rejects.toMatchObject(refused);
    // Đổi thứ không dính tới tiền thì được.
    await pool.query('UPDATE bookings SET guest_nickname = $2 WHERE id = $1', [
      id,
      'meo',
    ]);
  });

  it('giữ chỗ hết hạn nằm trong kỳ khoá vẫn dọn được', async () => {
    const { rows } = await pool.query<{ id: string }>(
      `INSERT INTO bookings (hotel_id, channel_code, status, hold_expires_at)
       VALUES ($1, 'g2j', 'held', now() - interval '1 minute') RETURNING id`,
      [hotelA],
    );
    await pool.query(
      `INSERT INTO booking_rooms (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
       VALUES ($1, $2, $3, 'hour', $4, $5)`,
      [
        hotelA,
        rows[0].id,
        typeIds[hotelA],
        at('2026-05-05T09:00:00'),
        at('2026-05-05T10:00:00'),
      ],
    );
    await lock('KT', '2026-05-01').expect(200);
    await get('LT', '/bookings/availability', {
      startsAt: new Date(Date.now() + 3_600_000).toISOString(),
      endsAt: new Date(Date.now() + 7_200_000).toISOString(),
    }).expect(200);
    const { rows: after } = await pool.query(
      'SELECT status FROM bookings WHERE id = $1',
      [rows[0].id],
    );
    expect(after).toEqual([{ status: 'expired' }]);
  });

  it('nhập đơn vào kỳ đã khoá: chặn cả khi đã xác nhận; mở khoá thì nhập được', async () => {
    await addRoom();
    await addRoom();
    const stay: [string, string] = [
      '2026-11-05T09:00:00',
      '2026-11-05T10:00:00',
    ];
    // Giữ chỗ chưa xác nhận không chặn khoá kỳ (chưa có số đối soát): quầy gõ dở lúc kỳ
    // bị khoá thì bước xác nhận bị trigger chặn.
    const pending = await send('post', 'LT', '/bookings', {
      ...holdBody([stay]),
      confirmEndedPeriod: true,
    }).expect(201);
    const { bookingId: pendingId } = pending.body as { bookingId: string };
    await lock('KT', '2026-11-01').expect(200);
    expect(
      (
        await send('post', 'LT', `/bookings/${pendingId}/confirm`, {}).expect(
          409,
        )
      ).body,
    ).toMatchObject(locked);
    await send('post', 'LT', `/bookings/${pendingId}/release-hold`, {}).expect(
      200,
    );

    for (const extra of [{}, { confirmEndedPeriod: true }]) {
      const refused = await send('post', 'LT', '/bookings', {
        ...holdBody([stay]),
        ...extra,
      }).expect(409);
      expect(refused.body).toMatchObject({
        ...locked,
        message: expect.stringContaining('01/11–15/11/2026'),
      });
    }
    // Kênh khác không bị khoá theo (vẫn hỏi vì kỳ đã qua).
    await send('post', 'LT', '/bookings', {
      ...holdBody([stay], 'zalo'),
      confirmEndedPeriod: true,
    }).expect(201);
    await unlock('CHU', '2026-11-01').expect(200);
    await send('post', 'LT', '/bookings', {
      ...holdBody([stay]),
      confirmEndedPeriod: true,
    }).expect(201);
  });

  it('còn đơn chưa kết thúc, kỳ chưa hết, ngày đầu kỳ sai, kênh khách trả thẳng: không khoá', async () => {
    await stayed('2026-06-10', 'g2j', { end: undefined });
    const open = await lock('KT', '2026-06-01').expect(409);
    expect(open.body).toMatchObject({
      errorCode: 'settlement_period_has_open',
      message: expect.stringContaining('1 đơn'),
    });
    await lock('KT', '2026-06-02').expect(400);
    await lock('KT', '2026-06-01', 'walk_in').expect(400);
    await lock('KT', '2026-06-01', 'khong_co').expect(400);
    const next = new Date();
    next.setUTCMonth(next.getUTCMonth() + 2, 1);
    const future = await lock('KT', next.toISOString().slice(0, 10)).expect(
      409,
    );
    expect(future.body).toMatchObject({
      errorCode: 'settlement_period_not_ended',
    });
  });

  it('mở kỳ chỉ mở của khách sạn mình; báo cáo G2J không lấy khoá của khách sạn khác', async () => {
    await stayed('2026-06-20');
    await stayed('2026-06-20', 'g2j', { hotelId: hotelB });
    const note = async (who: string) =>
      (
        (
          await get(who, '/settlements/g2j', {
            month: '2026-06',
            half: 2,
          }).expect(200)
        ).body as { notes: string[] }
      ).notes[0];
    await lock('KTB', '2026-06-16').expect(200);
    expect(await note('KT')).toContain('chưa khoá');
    await lock('KT', '2026-06-16').expect(200);
    await unlock('CHU', '2026-06-16').expect(200);
    expect(await note('KT')).toContain('chưa khoá');
    expect(await note('KTB')).toContain('đã khoá');
  });

  it('kênh chỉ khách sạn khác khai điều khoản thì không hiện trong danh sách kỳ', async () => {
    await pool.query(
      `INSERT INTO channels (code, name) VALUES ('kenh_rieng_b', 'Kênh riêng B')`,
    );
    await pool.query(
      `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, settlement_cycle)
       VALUES ($1, 'kenh_rieng_b', '2026-01-01', 'semi_monthly')`,
      [hotelB],
    );
    const codes = async (who: string) =>
      (
        (await get(who, '/settlements/locks', { month: '2026-06' }).expect(200))
          .body as SettlementPeriodRow[]
      ).map((p) => p.channelCode);
    expect(await codes('KTB')).toContain('kenh_rieng_b');
    expect(await codes('KT')).not.toContain('kenh_rieng_b');
  });

  it('ngày cuối kỳ vẫn là kỳ đang chạy: chưa khoá được, sửa giá và nhập đơn không hỏi', async () => {
    // Kỳ chỉ kết thúc ngày 15 hoặc cuối tháng: cho mọi kỳ kết thúc đúng hôm nay để không phụ
    // thuộc ngày chạy test, xong thì trả hàm cũ.
    const { rows } = await pool.query<{ def: string; today: string }>(
      `SELECT pg_get_functiondef('settlement_period'::regproc) AS def,
         (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date::text AS today`,
    );
    const { def, today } = rows[0];
    await pool.query(
      `CREATE OR REPLACE FUNCTION settlement_period(
         p_hotel uuid, p_channel text, p_day date, OUT period_from date, OUT period_to date
       ) LANGUAGE sql STABLE AS $$
         SELECT date_trunc('month', d)::date, d::date
         FROM (SELECT now() AT TIME ZONE 'Asia/Ho_Chi_Minh' AS d) t $$`,
    );
    try {
      const from = `${today.slice(0, 7)}-01`;
      const id = await stayed(today);
      expect((await periods(today.slice(0, 7)))[0]).toMatchObject({
        from,
        to: today,
        ended: false,
      });
      expect((await lock('KT', from).expect(409)).body).toMatchObject({
        errorCode: 'settlement_period_not_ended',
      });
      await send('put', 'QL', `/bookings/${id}/price`, PRICE).expect(200);
      await addRoom();
      await send(
        'post',
        'LT',
        '/bookings',
        holdBody([[`${today}T09:00:00`, `${today}T10:00:00`]]),
      ).expect(201);
    } finally {
      await pool.query(def);
    }
  });

  it('khoá kỳ chờ lượt sửa đang ghi dở, không để lọt', async () => {
    const id = await stayed('2026-07-10');
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(
        'UPDATE bookings SET list_price_vnd = 900000 WHERE id = $1',
        [id],
      );
      let done = false;
      const locking = lock('KT', '2026-07-01').then((r) => {
        done = true;
        return r;
      });
      await new Promise((r) => setTimeout(r, 300));
      expect(done).toBe(false);
      await client.query('COMMIT');
      expect((await locking).status).toBe(200);
    } finally {
      client.release();
    }
  });

  it('kênh đối soát theo tháng: một kỳ là cả tháng; báo cáo G2J ghi kỳ đã khoá', async () => {
    await pool.query(
      `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, settlement_cycle)
       VALUES ($1, 'g2j', '2026-08-01', 'monthly')`,
      [hotelA],
    );
    await stayed('2026-08-20');
    expect(await periods('2026-08')).toMatchObject([
      // Dòng điều khoản này không có hoa hồng: đơn chưa tính được công nợ.
      { from: '2026-08-01', to: '2026-08-31', counted: 0, missingTerms: 1 },
    ]);
    const notes = async () =>
      (
        (
          await get('KT', '/settlements/g2j', {
            month: '2026-08',
            half: 2,
          }).expect(200)
        ).body as { notes: string[] }
      ).notes[0];
    expect(await notes()).toContain('chưa khoá');
    await lock('KT', '2026-08-01').expect(200);
    expect(await notes()).toContain('đã khoá');
  });

  it('điều khoản đổi kỳ giữa tháng: tháng đó giữ kỳ cũ, tháng sau mới đổi', async () => {
    await pool.query(
      `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, settlement_cycle)
       VALUES ($1, 'zalo', '2026-09-10', 'monthly')`,
      [hotelA],
    );
    expect(await periods('2026-09', 'zalo')).toMatchObject([
      { from: '2026-09-01', to: '2026-09-15' },
      { from: '2026-09-16', to: '2026-09-30' },
    ]);
    expect(await periods('2026-10', 'zalo')).toMatchObject([
      { from: '2026-10-01', to: '2026-10-31' },
    ]);
  });

  it('ghi chú kỳ của báo cáo G2J theo điều khoản ngày 1, như lúc khoá', async () => {
    await pool.query(
      `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, settlement_cycle)
       VALUES ($1, 'g2j', '2026-10-10', 'semi_monthly')`,
      [hotelA],
    );
    // Tháng 10 vẫn là một kỳ cả tháng theo điều khoản tháng 8.
    const report = await get('KT', '/settlements/g2j', {
      month: '2026-10',
      half: 2,
    }).expect(200);
    expect((report.body as { notes: string[] }).notes.join()).toContain(
      'semi_monthly',
    );
  });

  it.each([
    [
      'khoá',
      'bị khoá tài khoản',
      'KT',
      'is_active = false',
      'is_active = true',
      401,
    ],
    [
      'khoá',
      'bị hạ vai trò',
      'KT',
      `role = 'manager'`,
      `role = 'accountant'`,
      403,
    ],
    [
      'mở',
      'bị hạ vai trò',
      'CHU',
      `role = 'accountant'`,
      `role = 'owner'`,
      403,
    ],
  ] as const)(
    'người %s kỳ %s trong lúc chờ thì không làm được',
    async (action, _name, who, change, restore, status) => {
      if (action === 'mở') await lock('KT', '2026-01-01').expect(200);
      const client = await pool.connect();
      try {
        await client.query('BEGIN');
        // Như StaffService: giữ dòng nhân viên rồi đổi, chưa COMMIT.
        await client.query(
          `UPDATE staff SET ${change} WHERE hotel_id = $1 AND code = $2`,
          [hotelA, who],
        );
        const { rows: me } = await client.query<{ pid: number }>(
          'SELECT pg_backend_pid() AS pid',
        );
        const pending = (
          action === 'khoá'
            ? lock(who, '2026-01-01')
            : unlock(who, '2026-01-01')
        ).then((r) => r);
        // Chỉ COMMIT khi yêu cầu đã qua cửa kiểm quyền và đang chờ khoá.
        await vi.waitFor(
          async () => {
            const { rows } = await pool.query(
              `SELECT 1 FROM pg_stat_activity WHERE $1 = ANY(pg_blocking_pids(pid))`,
              [me[0].pid],
            );
            expect(rows).toHaveLength(1);
          },
          { timeout: 3_000, interval: 20 },
        );
        await client.query('COMMIT');
        expect((await pending).status).toBe(status);
      } finally {
        await client.query('ROLLBACK');
        client.release();
        await pool.query(
          `UPDATE staff SET ${restore} WHERE hotel_id = $1 AND code = $2`,
          [hotelA, who],
        );
      }
    },
  );
});
