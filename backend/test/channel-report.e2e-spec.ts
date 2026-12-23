import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import type { ChannelReport } from '../src/settlement/channel-report.js';
import type { G2jSettlementReport } from '../src/settlement/g2j-settlement.js';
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
const report = async (who: string, from: string, to: string) =>
  (await get(who, '/settlements/channels', { from, to }).expect(200))
    .body as ChannelReport;
const channel = (r: ChannelReport, code: string) =>
  r.channels.find((c) => c.channelCode === code);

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

const pay = async (
  bookingId: string,
  kind: 'booking' | 'extra',
  method: 'cash' | 'banking',
  amount: number,
) => {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO payments (hotel_id, booking_id, kind, method, amount_vnd, request_id)
     VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
    [hotelA, bookingId, kind, method, amount, randomUUID()],
  );
  return rows[0].id;
};

/** Khoản chuyển khoản 170k đã ghi rồi hoàn hết, kèm dòng duyệt ở trạng thái cho trước. */
async function refundedBanking(
  bookingId: string,
  refundMethod: 'cash' | 'banking',
  review: { status: string; outcome?: string; receivedVnd?: number },
) {
  const paymentId = await pay(bookingId, 'booking', 'banking', 170_000);
  await pool.query(
    `INSERT INTO payments
       (hotel_id, booking_id, kind, method, amount_vnd, corrects_id, request_id)
     VALUES ($1, $2, 'booking', $3, -170000, $4, $5)`,
    [hotelA, bookingId, refundMethod, paymentId, randomUUID()],
  );
  const reviewed = review.outcome !== undefined;
  await pool.query(
    `INSERT INTO payment_reviews (payment_id, hotel_id, booking_id, status, outcome,
       received_vnd, expected_vnd, reviewed_by, reviewed_at)
     SELECT $1, $2, $3, $4, $5, $6, $7,
       CASE WHEN $8 THEN (SELECT id FROM staff WHERE hotel_id = $2 AND code = 'CHU') END,
       CASE WHEN $8 THEN now() END`,
    [
      paymentId,
      hotelA,
      bookingId,
      review.status,
      review.outcome ?? null,
      review.receivedVnd ?? null,
      reviewed ? 170_000 : null,
      reviewed,
    ],
  );
}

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

  // Ghi nhận 23:30 ngày 31/10 giờ VN, trả phòng tháng 11: vắt qua kỳ.
  await booking({
    channel: 'g2j',
    confirmedAt: '2026-10-31T23:30:00',
    from: '2026-11-01T09:00:00',
    to: '2026-11-01T10:00:00',
    end: 'checked_out',
  });
  // Ghi nhận 00:30 ngày 1/11 giờ VN (31/10 theo UTC). Khách trả tại khách sạn.
  const paidAtHotel = await booking({
    channel: 'g2j',
    confirmedAt: '2026-11-01T00:30:00',
    from: '2026-11-20T09:00:00',
    to: '2026-11-20T10:00:00',
    end: 'checked_out',
  });
  await pay(paidAtHotel, 'booking', 'cash', 170_000);
  await pay(paidAtHotel, 'extra', 'cash', 50_000);
  // Bốn đơn không vào tổng.
  await booking({
    channel: 'g2j',
    confirmedAt: '2026-11-02T08:00:00',
    from: '2026-11-03T09:00:00',
    to: '2026-11-03T10:00:00',
    end: 'no_show',
  });
  await booking({
    channel: 'g2j',
    confirmedAt: '2026-11-02T08:00:00',
    from: '2026-11-04T09:00:00',
    to: '2026-11-04T10:00:00',
    end: 'cancelled',
  });
  await booking({
    channel: 'g2j',
    confirmedAt: '2026-11-02T08:00:00',
    from: '2026-11-05T09:00:00',
    to: '2026-11-05T10:00:00',
  });
  await booking({
    channel: 'g2j',
    confirmedAt: '2026-11-02T08:00:00',
    from: '2026-11-06T09:00:00',
    to: '2026-11-06T10:00:00',
    end: 'checked_out',
    price: null,
  });
  // Kênh chưa có điều khoản, và khách tại quầy.
  await booking({
    channel: 'ez_agoda',
    confirmedAt: '2026-11-07T08:00:00',
    from: '2026-11-07T09:00:00',
    to: '2026-11-07T10:00:00',
    end: 'checked_out',
    price: 500_000,
  });
  const walkIn = await booking({
    channel: 'walk_in',
    confirmedAt: '2026-11-08T08:00:00',
    from: '2026-11-08T09:00:00',
    to: '2026-11-08T10:00:00',
    end: 'checked_out',
    price: 300_000,
  });
  await pay(walkIn, 'booking', 'cash', 270_000);
  // Khách sạn khác.
  await booking({
    hotelId: hotelB,
    channel: 'g2j',
    confirmedAt: '2026-11-09T08:00:00',
    from: '2026-11-09T09:00:00',
    to: '2026-11-09T10:00:00',
    end: 'checked_out',
    price: 910_000,
  });
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('GET /settlements/channels', () => {
  it('đơn vắt qua kỳ: tổng ở ngày ghi nhận, công nợ ở ngày trả phòng', async () => {
    const october = await report('CHU', '2026-10-01', '2026-10-31');
    expect(october.channels).toHaveLength(1);
    const g2j = channel(october, 'g2j');
    expect(g2j?.recorded).toMatchObject({ bookings: 1, valueVnd: 190_000 });
    expect(g2j?.settled).toMatchObject({ bookings: 0, channelNetVnd: 0 });
  });

  it('G2J: tách đơn đang ở, huỷ, cần xem; tính ngày theo giờ khách sạn', async () => {
    const november = await report('KT', '2026-11-01', '2026-11-30');
    expect(channel(november, 'g2j')).toEqual({
      channelCode: 'g2j',
      channelName: 'G2J',
      recorded: {
        bookings: 1,
        valueVnd: 190_000,
        hotelCollectedVnd: 170_000,
        extraCollectedVnd: 50_000,
        bookingsWithUnconfirmedBanking: 0,
        open: 1,
        notCounted: 1,
        needsReview: 2,
      },
      settled: {
        bookings: 2,
        commissionVnd: 61_560,
        serviceFeeVnd: 3_000,
        // (190.000 − 30.780) + (190.000 − 170.000 − 30.780 − 3.000)
        channelNetVnd: 145_440,
        missingTerms: 0,
        open: 1,
        needsReview: 2,
        bookingsWithUnconfirmedBanking: 0,
      },
    });
  });

  it('thiếu điều khoản thì công nợ null; khách tại quầy không có công nợ', async () => {
    const november = await report('QL', '2026-11-01', '2026-11-30');
    expect(channel(november, 'ez_agoda')?.settled).toMatchObject({
      bookings: 0,
      channelNetVnd: null,
      missingTerms: 1,
    });
    expect(channel(november, 'walk_in')?.settled).toBeNull();
    expect(november.totals).toEqual({
      bookings: 3,
      valueVnd: 190_000 + 490_000 + 290_000,
      hotelCollectedVnd: 440_000,
      extraCollectedVnd: 50_000,
      bookingsWithUnconfirmedBanking: 0,
      open: 1,
      notCounted: 1,
      needsReview: 2,
    });
  });

  it('kênh khách trả thẳng đã khai điều khoản mà thiếu số: chưa biết, không phải không có công nợ', async () => {
    for (const day of ['10', '20']) {
      await booking({
        channel: 'zalo',
        confirmedAt: `2027-03-${day}T08:00:00`,
        from: `2027-03-${day}T09:00:00`,
        to: `2027-03-${day}T10:00:00`,
        end: 'checked_out',
      });
    }
    const zalo = async (from: string, to: string) =>
      channel(await report('CHU', from, to), 'zalo');
    // Dòng đầu của khách sạn khác: không tính cho khách sạn này.
    await pool.query(
      `INSERT INTO channel_terms (hotel_id, channel_code, effective_from)
       VALUES ($1, 'zalo', '2027-03-01'), ($2, 'zalo', '2027-03-15')`,
      [hotelB, hotelA],
    );
    // Trước ngày hiệu lực: chưa có điều khoản.
    expect((await zalo('2027-03-01', '2027-03-14'))?.settled).toBeNull();
    // Hiệu lực giữa kỳ, và từ trước kỳ.
    expect((await zalo('2027-03-01', '2027-03-31'))?.settled).toMatchObject({
      bookings: 0,
      channelNetVnd: null,
    });
    expect((await zalo('2027-03-16', '2027-03-31'))?.settled).toMatchObject({
      channelNetVnd: null,
      missingTerms: 1,
    });
  });

  it('công nợ G2J cả tháng bằng tổng hai kỳ của báo cáo đối soát G2J', async () => {
    const paid = await booking({
      channel: 'g2j',
      confirmedAt: '2026-12-10T08:00:00',
      from: '2026-12-10T09:00:00',
      to: '2026-12-10T10:00:00',
      end: 'checked_out',
    });
    // Khoản chuyển khoản còn chờ duyệt.
    const paymentId = await pay(paid, 'booking', 'banking', 100_000);
    await pool.query(
      `INSERT INTO payment_reviews (payment_id, hotel_id, booking_id, status)
       VALUES ($1, $2, $3, 'pending')`,
      [paymentId, hotelA, paid],
    );
    await booking({
      channel: 'g2j',
      confirmedAt: '2026-12-16T08:00:00',
      from: '2026-12-16T09:00:00',
      to: '2026-12-16T10:00:00',
      end: 'checked_out',
      price: 333_333,
    });
    const december = await report('CHU', '2026-12-01', '2026-12-31');
    const settled = channel(december, 'g2j')?.settled;
    expect(december.totals.bookingsWithUnconfirmedBanking).toBe(1);
    const halves: G2jSettlementReport[] = [];
    for (const half of [1, 2]) {
      const response = await get('CHU', '/settlements/g2j', {
        month: '2026-12',
        half,
      }).expect(200);
      halves.push(response.body as G2jSettlementReport);
    }
    const sum = (f: (r: G2jSettlementReport) => number) =>
      halves.reduce((total, r) => total + f(r), 0);
    expect(settled).toMatchObject({
      bookings: sum((r) => r.totals.bookings),
      commissionVnd: sum((r) => r.totals.commissionVnd),
      serviceFeeVnd: sum((r) => r.totals.serviceFeeVnd),
      channelNetVnd: sum((r) => r.totals.channelNetVnd),
      bookingsWithUnconfirmedBanking: sum(
        (r) => r.pending.bookingsWithUnconfirmedBanking,
      ),
    });
    expect(settled?.bookings).toBe(2);
    expect(settled?.bookingsWithUnconfirmedBanking).toBe(1);
  });

  it('chuyển khoản đã hoàn hết: không báo khi chưa nhận tiền, vẫn báo khi đã nhận', async () => {
    const cases = {
      pending: ['banking', { status: 'pending' }],
      notReceived: [
        'banking',
        { status: 'reviewed', outcome: 'not_received', receivedVnd: 0 },
      ],
      received: [
        'banking',
        { status: 're_review', outcome: 'matched', receivedVnd: 170_000 },
      ],
      // Hoàn tiền mặt: số phải nhận qua chuyển khoản vẫn là 170k.
      cashRefund: ['cash', { status: 'pending' }],
    } as const;
    // Mỗi trường hợp một ngày riêng để đọc từng số.
    let day = 10;
    const counts: Record<string, unknown> = {};
    for (const [name, [refund, review]] of Object.entries(cases)) {
      const date = `2027-01-${day}`;
      const id = await booking({
        channel: 'g2j',
        confirmedAt: `${date}T08:00:00`,
        from: `${date}T09:00:00`,
        to: `${date}T10:00:00`,
        end: 'checked_out',
      });
      await refundedBanking(id, refund, review);
      const g2j = channel(await report('KT', date, date), 'g2j');
      counts[name] = [
        g2j?.recorded.bookingsWithUnconfirmedBanking,
        g2j?.settled?.bookingsWithUnconfirmedBanking,
      ];
      day += 1;
    }
    expect(counts).toEqual({
      pending: [0, 0],
      notReceived: [0, 0],
      received: [1, 1],
      cashRefund: [1, 1],
    });
  });

  it('chỉ thấy đơn khách sạn mình, không trả thông tin khách', async () => {
    const other = await report('KTB', '2026-11-01', '2026-11-30');
    expect(other.totals).toMatchObject({ bookings: 1, valueVnd: 900_000 });
    const mine = await report('CHU', '2026-11-01', '2026-11-30');
    expect(JSON.stringify(mine)).not.toContain(NICKNAME);
  });

  it('lễ tân 403, chưa đăng nhập 401, khoảng ngày sai 400', async () => {
    const path = '/settlements/channels';
    const ok = { from: '2026-11-01', to: '2026-11-30' };
    await get('LT', path, ok).expect(403);
    await http().get(path).query(ok).expect(401);
    await get('CHU', path, { from: ok.to, to: ok.from }).expect(400);
    await get('CHU', path, { from: ok.from }).expect(400);
  });
});
