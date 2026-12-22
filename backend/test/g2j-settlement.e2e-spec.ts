import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import type { G2jSettlementReport } from '../src/settlement/g2j-settlement.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const FULL_NAME = 'Nguyen Van Mau';
const NICKNAME = 'gau.truc';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
const typeIds: Record<string, string> = {};
const tokens: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });
const report = (who: string, query: object) =>
  http().get('/settlements/g2j').query(query).set(auth(who));

const at = (s: string) => new Date(`${s}+07:00`);

interface Stay {
  hotelId?: string;
  channel?: string;
  nonRefundable?: boolean;
  from: string;
  to: string;
  /** Giờ trả phòng thật; không có thì chưa nhận phòng. */
  checkedOut?: string;
  noShow?: boolean;
  cancelledAt?: string;
}

/** Đơn 200k, khách sạn giảm 10k, G2J bù 20k (ví dụ mục 12), mỗi đơn một phòng riêng. */
async function booking(s: Stay) {
  const hotelId = s.hotelId ?? hotelA;
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, non_refundable, guest_nickname,
       guest_full_name, list_price_vnd, hotel_discount_vnd, channel_discount_vnd)
     VALUES ($1, $2, $3, $4, $5, 200000, 10000, 20000) RETURNING id`,
    [hotelId, s.channel ?? 'g2j', s.nonRefundable ?? false, NICKNAME, FULL_NAME],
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
  if (s.checkedOut) {
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE id = $1`,
      [stayId, at(s.from)],
    );
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
      [stayId, at(s.checkedOut)],
    );
  }
  if (s.noShow) {
    await pool.query(`UPDATE booking_rooms SET status = 'no_show' WHERE id = $1`, [
      stayId,
    ]);
  }
  if (s.cancelledAt) {
    await pool.query(
      `UPDATE bookings SET status = 'cancelled', cancelled_at = $2 WHERE id = $1`,
      [bookingId, at(s.cancelledAt)],
    );
  }
  return bookingId;
}

async function pay(
  bookingId: string,
  kind: 'booking' | 'extra',
  method: 'cash' | 'banking',
  amount: number,
) {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO payments (hotel_id, booking_id, kind, method, amount_vnd, request_id)
     VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
    [hotelA, bookingId, kind, method, amount, randomUUID()],
  );
  return rows[0].id;
}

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
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('GET /settlements/g2j', () => {
  const ids: Record<string, string> = {};

  beforeAll(async () => {
    // Kỳ 1 tháng 11: trả phòng thật 23:30 ngày 15 (giờ VN, đã là 16:30 UTC). Khung đặt
    // 21:00–22:00 để không chung block nào với early16 (23:00): mỗi đơn một phòng mới, block
    // tạo trước khi có phòng sau nên total có thể chỉ là 1.
    ids.late15 = await booking({
      from: '2026-11-15T21:00:00',
      to: '2026-11-15T22:00:00',
      checkedOut: '2026-11-15T23:30:00',
    });
    // Khách trả tiền tại khách sạn: có phí dịch vụ, khách sạn nợ kênh.
    ids.paidAtHotel = await booking({
      from: '2026-11-03T19:00:00',
      to: '2026-11-03T20:00:00',
      checkedOut: '2026-11-03T20:00:00',
    });
    await pay(ids.paidAtHotel, 'booking', 'cash', 170_000);
    // Thu thêm tại quầy: không vào hoa hồng.
    await pay(ids.late15, 'extra', 'cash', 50_000);
    // Không hoàn tiền, khách huỷ: vẫn tính công nợ.
    ids.nonRefundable = await booking({
      nonRefundable: true,
      from: '2026-11-05T19:00:00',
      to: '2026-11-05T20:00:00',
      cancelledAt: '2026-11-04T10:00:00',
    });
    // Đơn thường không đến: chờ người quyết, không cộng.
    ids.noShow = await booking({
      from: '2026-11-06T19:00:00',
      to: '2026-11-06T20:00:00',
      noShow: true,
    });
    // Huỷ đúng hạn: không tính.
    ids.cancelledInTime = await booking({
      from: '2026-11-07T19:00:00',
      to: '2026-11-07T20:00:00',
      cancelledAt: '2026-11-07T10:00:00',
    });
    // Chuyển khoản đang chờ duyệt: vẫn cộng theo số ghi, nhưng được báo riêng.
    ids.pendingBanking = await booking({
      from: '2026-11-08T19:00:00',
      to: '2026-11-08T20:00:00',
      checkedOut: '2026-11-08T20:00:00',
    });
    const paymentId = await pay(ids.pendingBanking, 'booking', 'banking', 170_000);
    await pool.query(
      `INSERT INTO payment_reviews (payment_id, hotel_id, booking_id, status)
       VALUES ($1, $2, $3, 'pending')`,
      [paymentId, hotelA, ids.pendingBanking],
    );

    // Kỳ 2: trả phòng 00:30 ngày 16 (giờ VN).
    ids.early16 = await booking({
      from: '2026-11-15T23:00:00',
      to: '2026-11-16T01:00:00',
      checkedOut: '2026-11-16T00:30:00',
    });
    // Kênh khác và khách sạn khác: không lẫn vào.
    ids.zalo = await booking({
      channel: 'zalo',
      from: '2026-11-09T19:00:00',
      to: '2026-11-09T20:00:00',
      checkedOut: '2026-11-09T20:00:00',
    });
    ids.otherHotel = await booking({
      hotelId: hotelB,
      from: '2026-11-10T19:00:00',
      to: '2026-11-10T20:00:00',
      checkedOut: '2026-11-10T20:00:00',
    });
  });

  it('chỉ Chủ, Quản lý, Kế toán xem được', async () => {
    const query = { month: '2026-11', half: '1' };
    for (const who of ['CHU', 'QL', 'KT']) await report(who, query).expect(200);
    await report('LT', query).expect(403);
    await http().get('/settlements/g2j').query(query).expect(401);
  });

  it('sai tháng hoặc kỳ thì 400; không nhận hotelId từ client', async () => {
    await report('KT', { month: '2026-13', half: '1' }).expect(400);
    await report('KT', { month: '2026-11', half: '3' }).expect(400);
    await report('KT', { month: '2026-11', half: '1', hotelId: hotelB }).expect(
      400,
    );
  });

  it('kỳ 1: công thức theo mục 3, phần chưa rõ để riêng', async () => {
    const { body } = await report('KT', { month: '2026-11', half: '1' }).expect(
      200,
    );
    const r = body as G2jSettlementReport;
    expect(r.period).toEqual({
      month: '2026-11',
      half: 1,
      from: '2026-11-01',
      to: '2026-11-15',
    });
    expect(r.termsCycle).toBe('semi_monthly');
    const byId = new Map(r.lines.map((l) => [l.bookingId, l]));
    expect([...byId.keys()].sort()).toEqual(
      [
        ids.late15,
        ids.paidAtHotel,
        ids.nonRefundable,
        ids.noShow,
        ids.cancelledInTime,
        ids.pendingBanking,
      ].sort(),
    );
    expect(byId.get(ids.late15)).toMatchObject({
      settleOn: '2026-11-15',
      inTotals: true,
      debtVnd: 190_000,
      commissionVnd: 30_780,
      serviceFeeVnd: 0,
      channelNetVnd: 159_220,
      extraCollectedVnd: 50_000,
    });
    expect(byId.get(ids.paidAtHotel)).toMatchObject({
      debtVnd: 20_000,
      serviceFeeVnd: 3_000,
      channelNetVnd: -13_780,
    });
    expect(byId.get(ids.noShow)).toMatchObject({
      state: 'needs_review',
      inTotals: false,
    });
    expect(byId.get(ids.pendingBanking)).toMatchObject({
      inTotals: true,
      bankingUnconfirmed: 1,
    });
    // Vào tổng: late15, nonRefundable (190k qua kênh), paidAtHotel, pendingBanking (trả tại KS).
    expect(r.totals).toEqual({
      bookings: 4,
      commissionBaseVnd: 760_000,
      debtVnd: 190_000 * 2 + 20_000 * 2,
      commissionVnd: 30_780 * 4,
      serviceFeeVnd: 6_000,
      channelNetVnd: 159_220 * 2 - 13_780 * 2,
    });
    expect(r.pending).toEqual({
      needsReview: 1,
      open: 0,
      notCounted: 1,
      extraNotCommissionedVnd: 50_000,
      bookingsWithUnconfirmedBanking: 1,
    });
    expect(r.notes.length).toBeGreaterThan(0);
  });

  it('kỳ 2 theo ngày check-out giờ khách sạn', async () => {
    const { body } = await report('KT', { month: '2026-11', half: '2' }).expect(
      200,
    );
    const r = body as G2jSettlementReport;
    expect(r.period.to).toBe('2026-11-30');
    expect(r.lines.map((l) => l.bookingId)).toEqual([ids.early16]);
    expect(r.lines[0].settleOn).toBe('2026-11-16');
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
    const unconfirmed: Record<string, number> = {};
    const bookingIds: Record<string, string> = {};
    let day = 10;
    for (const [name, [refund, review]] of Object.entries(cases)) {
      bookingIds[name] = await booking({
        from: `2027-01-${day}T19:00:00`,
        to: `2027-01-${day}T20:00:00`,
        checkedOut: `2027-01-${day}T20:00:00`,
      });
      await refundedBanking(bookingIds[name], refund, review);
      day += 1;
    }
    const { body } = await report('KT', { month: '2027-01', half: '1' }).expect(
      200,
    );
    const r = body as G2jSettlementReport;
    for (const name of Object.keys(cases)) {
      unconfirmed[name] = r.lines.find(
        (l) => l.bookingId === bookingIds[name],
      )!.bankingUnconfirmed;
    }
    expect(unconfirmed).toEqual({
      pending: 0,
      notReceived: 0,
      received: 1,
      cashRefund: 1,
    });
    expect(r.pending.bookingsWithUnconfirmedBanking).toBe(2);
  });

  it('khách sạn khác chỉ thấy đơn của mình; không trả tên khách', async () => {
    const { body, text } = await report('KTB', {
      month: '2026-11',
      half: '1',
    }).expect(200);
    const r = body as G2jSettlementReport;
    expect(r.lines.map((l) => l.bookingId)).toEqual([ids.otherHotel]);
    const own = await report('KT', { month: '2026-11', half: '1' }).expect(200);
    for (const raw of [text, own.text]) {
      expect(raw).not.toContain(FULL_NAME);
      expect(raw).not.toContain(NICKNAME);
    }
  });
});
