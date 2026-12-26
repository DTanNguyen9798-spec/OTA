import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import type { DailyReport } from '../src/report/daily-report.js';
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
const get = (who: string, query: object) =>
  http()
    .get('/reports/daily')
    .query(query)
    .set({ Authorization: `Bearer ${tokens[who]}` });
const report = async (date: string, who = 'CHU') =>
  (await get(who, { date }).expect(200)).body as DailyReport;

const at = (s: string) => new Date(`${s}+07:00`);

async function insert(sql: string, params: unknown[]) {
  const { rows } = await pool.query<{ id: string }>(sql, params);
  return rows[0].id;
}

/** Giữ chỗ: `confirmed_at` trống. */
const booking = (confirmed = true, hotelId = hotelA) =>
  insert(
    `INSERT INTO bookings (hotel_id, channel_code, guest_nickname, status, hold_expires_at,
       confirmed_at)
     VALUES ($1, 'walk_in', $2, $3, $4, $5) RETURNING id`,
    [
      hotelId,
      NICKNAME,
      confirmed ? 'confirmed' : 'held',
      confirmed ? null : at('2030-01-01T00:00:00'),
      confirmed ? at('2026-01-01T00:00:00') : null,
    ],
  );

/** Một lượt ở, mỗi lượt một phòng riêng. */
async function stay(
  bookingId: string,
  from: string,
  to: string,
  end: 'reserved' | 'checked_in' | 'checked_out' | 'no_show',
  { hotelId = hotelA, movedFrom = null as string | null } = {},
) {
  const roomId = await insert(
    `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3) RETURNING id`,
    [hotelId, typeIds[hotelId], `P${randomUUID().slice(0, 8).toUpperCase()}`],
  );
  const id = await insert(
    `INSERT INTO booking_rooms (hotel_id, booking_id, room_type_id, room_id, stay_type,
       starts_at, ends_at, moved_from_id)
     VALUES ($1, $2, $3, $4, 'hour', $5, $6, $7) RETURNING id`,
    [hotelId, bookingId, typeIds[hotelId], roomId, at(from), at(to), movedFrom],
  );
  if (end === 'no_show') {
    await pool.query(
      `UPDATE booking_rooms SET status = 'no_show' WHERE id = $1`,
      [id],
    );
  } else if (end !== 'reserved') {
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE id = $1`,
      [id, at(from)],
    );
  }
  if (end === 'checked_out') {
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
      [id, at(to)],
    );
  }
  return id;
}

const cancel = (bookingId: string, when: string) =>
  pool.query(
    `UPDATE bookings SET status = 'cancelled', cancelled_at = $2 WHERE id = $1`,
    [bookingId, at(when)],
  );

const pay = (
  bookingId: string,
  method: 'cash' | 'banking',
  amount: number,
  when: string,
  { corrects = null as string | null, hotelId = hotelA, kind = 'booking' } = {},
) =>
  insert(
    `INSERT INTO payments (hotel_id, booking_id, kind, method, amount_vnd, corrects_id,
       request_id, created_at)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8) RETURNING id`,
    [
      hotelId,
      bookingId,
      kind,
      method,
      amount,
      corrects,
      randomUUID(),
      at(when),
    ],
  );

const review = (
  paymentId: string,
  status: string,
  outcome: string | null = null,
  receivedVnd: number | null = null,
) =>
  pool.query(
    `INSERT INTO payment_reviews (payment_id, hotel_id, booking_id, status, outcome,
       received_vnd, expected_vnd, reviewed_by, reviewed_at)
     SELECT p.id, p.hotel_id, p.booking_id, $2, $3::text, $4::bigint,
       CASE WHEN $3::text IS NOT NULL THEN p.amount_vnd END,
       CASE WHEN $3::text IS NOT NULL THEN
         (SELECT id FROM staff WHERE hotel_id = p.hotel_id AND code = 'CHU') END,
       CASE WHEN $3::text IS NOT NULL THEN now() END
     FROM payments p WHERE p.id = $1`,
    [paymentId, status, outcome, receivedVnd],
  );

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
    typeIds[hotelId] = await insert(
      `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard')
       RETURNING id`,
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
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

// Mỗi trường hợp dùng ngày riêng trong tháng 11/2026 để đọc từng số.
describe('GET /reports/daily', () => {
  it('qua nửa đêm: vào ngày nào tính ngày đó, theo giờ khách sạn; 00:00 thuộc ngày mới', async () => {
    const id = await booking();
    await stay(id, '2026-11-02T23:30:00', '2026-11-03T01:00:00', 'checked_out');
    // Vào đúng 00:00 ngày 3, và 23:59:59 ngày 3 (đơn 2 phòng = 2 lượt).
    await stay(id, '2026-11-03T00:00:00', '2026-11-03T02:00:00', 'checked_in');
    await stay(id, '2026-11-03T23:59:59', '2026-11-04T00:00:00', 'checked_out');
    expect((await report('2026-11-02')).stays).toEqual({
      checkedIn: 1,
      checkedOut: 0,
    });
    expect((await report('2026-11-03')).stays).toEqual({
      checkedIn: 2,
      checkedOut: 1,
    });
    expect((await report('2026-11-04')).stays).toEqual({
      checkedIn: 0,
      checkedOut: 1,
    });
  });

  it('chuyển phòng (cả qua nửa đêm) vẫn là một lượt vào, một lượt ra', async () => {
    const id = await booking();
    const first = await stay(
      id,
      '2026-11-05T20:00:00',
      '2026-11-05T22:00:00',
      'checked_out',
    );
    const second = await stay(
      id,
      '2026-11-05T22:00:00',
      '2026-11-06T00:30:00',
      'checked_out',
      { movedFrom: first },
    );
    await stay(
      id,
      '2026-11-06T00:30:00',
      '2026-11-06T03:00:00',
      'checked_out',
      {
        movedFrom: second,
      },
    );
    expect((await report('2026-11-05')).stays).toEqual({
      checkedIn: 1,
      checkedOut: 0,
    });
    expect((await report('2026-11-06')).stays).toEqual({
      checkedIn: 0,
      checkedOut: 1,
    });
  });

  it('sửa bớt khác ngày: ngày thu giữ nguyên, ngày sửa ghi riêng theo hình thức sửa', async () => {
    const id = await booking();
    const cash = await pay(id, 'cash', 500_000, '2026-11-08T23:59:59');
    await pay(id, 'cash', 40_000, '2026-11-08T10:00:00', { kind: 'extra' });
    const bank = await pay(id, 'banking', 300_000, '2026-11-08T12:00:00');
    await review(bank, 'reconciled_direct');
    await pay(id, 'cash', -200_000, '2026-11-09T00:00:00', { corrects: cash });
    await pay(id, 'cash', -30_000, '2026-11-09T09:00:00', { corrects: bank });
    expect((await report('2026-11-08')).money).toEqual({
      cash: { receivedVnd: 540_000, reducedVnd: 0 },
      banking: { receivedVnd: 300_000, reducedVnd: 0, unconfirmedVnd: 0 },
    });
    expect((await report('2026-11-09')).money).toEqual({
      cash: { receivedVnd: 0, reducedVnd: 230_000 },
      banking: { receivedVnd: 0, reducedVnd: 0, unconfirmedVnd: 0 },
    });
  });

  it('chuyển khoản chưa xác nhận: chờ, chờ lại, duyệt lệch; khoản chờ đếm lúc này', async () => {
    const id = await booking();
    const day = '2026-11-11T10:00:00';
    const before = (await report('2026-11-20')).now.pendingReviews;
    await review(await pay(id, 'banking', 1_000, day), 'pending');
    await review(
      await pay(id, 'banking', 20_000, day),
      're_review',
      'matched',
      20_000,
    );
    await review(
      await pay(id, 'banking', 300_000, day),
      'reviewed',
      'mismatched',
      1,
    );
    await review(
      await pay(id, 'banking', 4_000_000, day),
      'reviewed',
      'matched',
      4_000_000,
    );
    await review(
      await pay(id, 'banking', 50_000_000, day),
      'reconciled_direct',
    );
    // Hoàn hết khi còn chờ duyệt: vẫn nằm trong số thu vào nên vẫn là chưa xác nhận.
    const refunded = await pay(id, 'banking', 600_000_000, day);
    await review(refunded, 'pending');
    await pay(id, 'banking', -600_000_000, day, { corrects: refunded });
    expect((await report('2026-11-11')).money.banking).toEqual({
      receivedVnd: 654_321_000,
      reducedVnd: 600_000_000,
      unconfirmedVnd: 600_321_000,
    });
    // Ngày khác vẫn thấy: pending, re_review, và khoản đã hoàn còn nằm trong hàng chờ.
    expect((await report('2026-11-20')).now.pendingReviews).toBe(before + 3);
  });

  it('ghi nhầm chuyển khoản 23:50, sửa hết 00:10 hôm sau: ngày ghi vẫn báo chưa xác nhận', async () => {
    const id = await booking();
    const wrong = await pay(id, 'banking', 5_000_000, '2026-11-12T23:50:00');
    await review(wrong, 'pending');
    await pay(id, 'banking', -5_000_000, '2026-11-13T00:10:00', {
      corrects: wrong,
    });
    expect((await report('2026-11-12')).money.banking).toEqual({
      receivedVnd: 5_000_000,
      reducedVnd: 0,
      unconfirmedVnd: 5_000_000,
    });
    expect((await report('2026-11-13')).money.banking).toEqual({
      receivedVnd: 0,
      reducedVnd: 5_000_000,
      unconfirmedVnd: 0,
    });
  });

  it('hoàn một phần cùng ngày: chưa xác nhận tính cả khoản gốc, chưa trừ', async () => {
    const id = await booking();
    const part = await pay(id, 'banking', 500_000, '2026-11-15T09:00:00');
    await review(part, 'pending');
    await pay(id, 'banking', -200_000, '2026-11-15T10:00:00', {
      corrects: part,
    });
    expect((await report('2026-11-15')).money.banking).toEqual({
      receivedVnd: 500_000,
      reducedVnd: 200_000,
      unconfirmedVnd: 500_000,
    });
  });

  it('huỷ: theo lúc huỷ, bỏ giữ chỗ chưa xác nhận', async () => {
    const confirmed = await booking();
    await stay(
      confirmed,
      '2026-11-20T09:00:00',
      '2026-11-20T10:00:00',
      'reserved',
    );
    await cancel(confirmed, '2026-11-14T08:00:00');
    await cancel(await booking(false), '2026-11-14T08:00:00');
    expect((await report('2026-11-14')).bookings).toEqual({
      cancelled: 1,
      noShow: 0,
    });
    expect((await report('2026-11-20')).bookings.cancelled).toBe(0);
  });

  it('không đến: theo giờ hẹn, đơn nhiều phòng tính một lần', async () => {
    const two = await booking();
    await stay(two, '2026-11-16T23:00:00', '2026-11-17T01:00:00', 'no_show');
    await stay(two, '2026-11-17T00:30:00', '2026-11-17T02:00:00', 'no_show');
    // Một phòng khách có đến: không phải đơn không đến.
    const partly = await booking();
    await stay(partly, '2026-11-16T09:00:00', '2026-11-16T10:00:00', 'no_show');
    await stay(
      partly,
      '2026-11-16T09:00:00',
      '2026-11-16T10:00:00',
      'checked_out',
    );
    // Chốt không đến rồi huỷ: chỉ tính ở số huỷ.
    const cancelled = await booking();
    await stay(
      cancelled,
      '2026-11-16T09:00:00',
      '2026-11-16T10:00:00',
      'no_show',
    );
    await cancel(cancelled, '2026-11-17T09:00:00');
    expect((await report('2026-11-16')).bookings).toEqual({
      cancelled: 0,
      noShow: 1,
    });
    expect((await report('2026-11-17')).bookings).toEqual({
      cancelled: 1,
      noShow: 0,
    });
  });

  it('không đến: phòng khác của đơn hẹn từ hôm trước mà chưa chốt thì không kéo số về hôm trước', async () => {
    const id = await booking();
    await stay(id, '2026-11-18T09:00:00', '2026-11-18T10:00:00', 'reserved');
    await stay(id, '2026-11-19T09:00:00', '2026-11-19T10:00:00', 'no_show');
    expect((await report('2026-11-18')).bookings.noShow).toBe(0);
    expect((await report('2026-11-19')).bookings.noShow).toBe(1);
  });

  it('chỉ thấy khách sạn mình, không trả thông tin khách hay mã đơn', async () => {
    const id = await booking(true, hotelB);
    const day = '2026-11-25';
    const opts = { hotelId: hotelB };
    await stay(id, `${day}T09:00:00`, `${day}T10:00:00`, 'checked_out', opts);
    await stay(id, `${day}T11:00:00`, `${day}T12:00:00`, 'checked_in', opts);
    await pay(id, 'cash', 70_000, `${day}T09:00:00`, opts);
    const noShow = await booking(true, hotelB);
    await stay(noShow, `${day}T09:00:00`, `${day}T10:00:00`, 'no_show', opts);
    await cancel(await booking(true, hotelB), `${day}T09:00:00`);
    await review(
      await pay(id, 'banking', 80_000, `${day}T09:00:00`, opts),
      'pending',
    );

    const other = await report(day, 'KTB');
    expect(other).toMatchObject({
      date: day,
      stays: { checkedIn: 2, checkedOut: 1 },
      money: {
        cash: { receivedVnd: 70_000 },
        banking: { receivedVnd: 80_000, unconfirmedVnd: 80_000 },
      },
      bookings: { cancelled: 1, noShow: 1 },
      now: { pendingReviews: 1 },
    });
    const { rows } = await pool.query<{ code: string }>(
      'SELECT code FROM bookings WHERE id = $1',
      [id],
    );
    expect(JSON.stringify(other)).not.toContain(rows[0].code);
    expect(JSON.stringify(other)).not.toContain(NICKNAME);

    const { rows: waiting } = await pool.query<{ n: number }>(
      `SELECT count(*)::int AS n FROM payment_reviews
       WHERE hotel_id = $1 AND status IN ('pending', 're_review')`,
      [hotelA],
    );
    expect(await report(day)).toMatchObject({
      stays: { checkedIn: 0, checkedOut: 0 },
      money: {
        cash: { receivedVnd: 0, reducedVnd: 0 },
        banking: { receivedVnd: 0, reducedVnd: 0, unconfirmedVnd: 0 },
      },
      bookings: { cancelled: 0, noShow: 0 },
      now: { pendingReviews: waiting[0].n },
    });
  });

  it('chủ, quản lý, kế toán xem được; lễ tân 403; chưa đăng nhập 401', async () => {
    const query = { date: '2026-11-25' };
    for (const who of ['CHU', 'QL', 'KT']) await get(who, query).expect(200);
    await get('LT', query).expect(403);
    await http().get('/reports/daily').query(query).expect(401);
  });

  it('nhận hôm nay, chặn ngày mai và ngày sai', async () => {
    const { today } = await report('2026-11-25');
    expect((await report(today)).date).toBe(today);
    const tomorrow = new Date(Date.parse(today) + 86_400_000)
      .toISOString()
      .slice(0, 10);
    await get('CHU', { date: tomorrow }).expect(400);
    await get('CHU', { date: '2026-02-30' }).expect(400);
    await get('CHU', {}).expect(400);
  });
});
