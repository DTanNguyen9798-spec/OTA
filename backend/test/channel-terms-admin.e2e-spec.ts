import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { PlatformAdminService } from '../src/platform/platform-admin.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
// Số trong test chỉ để kiểm cách tính, không phải điều khoản thật.
const OLD_TERMS = {
  commissionBps: 1620,
  serviceFeeVnd: 3000,
  settlementCycle: 'semi_monthly',
  freeCancelMinutes: 0,
};

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelId: string;
let bookingId: string;
let today: string;
let tomorrow: string;
const tokens: Partial<Record<string, string>> = {};
let adminId: string;

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });
const termsAudit = async () =>
  (
    await pool.query<{
      action: string;
      actor_id: string;
      target_type: string;
      target_id: string;
      details: object;
    }>(
      `SELECT action, actor_id, target_type, target_id, details
       FROM platform_audit_log WHERE action LIKE 'channel_terms.%' ORDER BY id`,
    )
  ).rows;
const termsCount = async () =>
  (await pool.query('SELECT 1 FROM channel_terms')).rowCount;
/** Số đối soát của booking đã ra hôm 15/11/2026. */
const settlement = async () =>
  (
    await pool.query(
      `SELECT state, commission_vnd::int AS commission, channel_net_vnd::int AS net
       FROM booking_settlement WHERE booking_id = $1`,
      [bookingId],
    )
  ).rows[0];
const addDays = (date: string, days: number) =>
  new Date(Date.parse(`${date}T00:00:00Z`) + days * 86_400_000)
    .toISOString()
    .slice(0, 10);
const post = (body: object, who = 'QTHT', hotel = 'KSA') =>
  http()
    .post(`/platform/hotels/${hotel}/channel-terms`)
    .set(auth(who))
    .send(body);

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hasher = new PasswordHasher({ logN: 10 });
  hotelId = (
    await pool.query<{ id: string }>(
      `INSERT INTO hotels (name, code) VALUES ('A', 'KSA') RETURNING id`,
    )
  ).rows[0].id;
  await pool.query(
    `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, commission_bps,
       service_fee_vnd, settlement_cycle, free_cancel_minutes)
     VALUES ($1, 'g2j', '2026-01-01', 1620, 3000, 'semi_monthly', 0)`,
    [hotelId],
  );
  const typeId = (
    await pool.query<{ id: string }>(
      `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard')
       RETURNING id`,
      [hotelId],
    )
  ).rows[0].id;
  const roomId = (
    await pool.query<{ id: string }>(
      `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, '101') RETURNING id`,
      [hotelId, typeId],
    )
  ).rows[0].id;
  // Booking G2J đã ở xong hôm 15/11/2026, giá 200k, khách sạn giảm 10k, kênh giảm 20k.
  bookingId = (
    await pool.query<{ id: string }>(
      `INSERT INTO bookings (hotel_id, channel_code, list_price_vnd, hotel_discount_vnd,
         channel_discount_vnd)
       VALUES ($1, 'g2j', 200000, 10000, 20000) RETURNING id`,
      [hotelId],
    )
  ).rows[0].id;
  const stayId = (
    await pool.query<{ id: string }>(
      `INSERT INTO booking_rooms
         (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
       VALUES ($1, $2, $3, $4, 'hour', '2026-11-15T19:00:00+07:00',
         '2026-11-15T20:00:00+07:00') RETURNING id`,
      [hotelId, bookingId, typeId, roomId],
    )
  ).rows[0].id;
  await pool.query(
    `UPDATE booking_rooms SET status = 'checked_in',
       checked_in_at = '2026-11-15T19:00:00+07:00' WHERE id = $1`,
    [stayId],
  );
  await pool.query(
    `UPDATE booking_rooms SET status = 'checked_out',
       checked_out_at = '2026-11-15T20:00:00+07:00' WHERE id = $1`,
    [stayId],
  );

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

  await pool.query(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     VALUES ($1, 'CHU', 'CHU', 'owner', $2, false)`,
    [hotelId, await hasher.hash(PASSWORD)],
  );
  tokens.CHU = (
    (
      await http()
        .post('/auth/login')
        .send({ hotelCode: 'KSA', staffCode: 'CHU', password: PASSWORD })
        .expect(200)
    ).body as { token: string }
  ).token;
  tokens.QTHT = (
    await app
      .get(PlatformAdminService)
      .grant({ code: 'QTHT', displayName: 'Quản trị' })
  ).token;
  adminId = (
    await pool.query<{ id: string }>(
      "SELECT id FROM platform_admins WHERE code = 'QTHT'",
    )
  ).rows[0].id;
  today = (
    await pool.query<{ today: string }>(
      `SELECT to_char((now() AT TIME ZONE timezone)::date, 'YYYY-MM-DD') AS today
       FROM hotels WHERE id = $1`,
      [hotelId],
    )
  ).rows[0].today;
  tomorrow = addDays(today, 1);
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('điều khoản kênh', () => {
  it('liệt kê điều khoản của khách sạn, đánh dấu dòng đang áp dụng', async () => {
    const { body } = await http()
      .get('/platform/hotels/ksa/channel-terms')
      .set(auth('QTHT'))
      .expect(200);
    expect(body).toEqual({
      hotelCode: 'KSA',
      hotelName: 'A',
      today,
      terms: [
        {
          channelCode: 'g2j',
          channelName: 'G2J',
          effectiveFrom: '2026-01-01',
          ...OLD_TERMS,
          current: true,
        },
      ],
    });
    expect(await settlement()).toEqual({
      state: 'counted',
      commission: 30_780,
      net: 159_220,
    });
  });

  it('thêm dòng từ ngày mai: ghi nhật ký, booking đã ra giữ nguyên số', async () => {
    const terms = {
      channelCode: 'g2j',
      effectiveFrom: tomorrow,
      commissionBps: 2000,
      serviceFeeVnd: null,
      settlementCycle: 'monthly',
      freeCancelMinutes: 60,
    };
    const created = await post(terms).expect(201);
    expect(created.body).toEqual({
      ...terms,
      channelName: 'G2J',
      current: false,
    });
    expect(await termsAudit()).toEqual([
      {
        action: 'channel_terms.created',
        actor_id: adminId,
        target_type: 'hotel',
        target_id: hotelId,
        details: terms,
      },
    ]);
    // Số tiền đơn cũ không đổi; hạn huỷ đã chụp lúc tạo đơn cũng không đổi.
    expect(await settlement()).toEqual({
      state: 'counted',
      commission: 30_780,
      net: 159_220,
    });
    const { rows } = await pool.query(
      'SELECT free_cancel_minutes FROM bookings WHERE id = $1',
      [bookingId],
    );
    expect(rows[0].free_cancel_minutes).toBe(0);

    const list = (
      await http()
        .get('/platform/hotels/KSA/channel-terms')
        .set(auth('QTHT'))
        .expect(200)
    ).body as { terms: { effectiveFrom: string; current: boolean }[] };
    expect(list.terms.map((t) => [t.effectiveFrom, t.current])).toEqual([
      [tomorrow, false],
      ['2026-01-01', true],
    ]);
  });

  it('ngày hiệu lực hôm nay hoặc đã qua thì 409, không ghi gì', async () => {
    const before = await termsAudit();
    const count = await termsCount();
    for (const effectiveFrom of [today, addDays(today, -1), '2026-11-01']) {
      const response = await post({
        channelCode: 'ez_agoda',
        effectiveFrom,
        ...OLD_TERMS,
      }).expect(409);
      expect(response.body).toMatchObject({ errorCode: 'terms_not_future' });
    }
    expect(await termsAudit()).toEqual(before);
    expect(await termsCount()).toBe(count);
    expect(await settlement()).toMatchObject({ commission: 30_780 });
  });

  it('trùng ngày của cùng kênh thì 409; kênh hoặc khách sạn không có thì 404; sai 400', async () => {
    const before = await termsAudit();
    const count = await termsCount();
    const taken = await post({
      channelCode: 'g2j',
      effectiveFrom: tomorrow,
      ...OLD_TERMS,
    }).expect(409);
    expect(taken.body).toMatchObject({ errorCode: 'terms_date_taken' });
    await post({
      channelCode: 'khong_co',
      effectiveFrom: tomorrow,
      ...OLD_TERMS,
    }).expect(404);
    await post(
      { channelCode: 'g2j', effectiveFrom: addDays(today, 2), ...OLD_TERMS },
      'QTHT',
      'KHONGCO',
    ).expect(404);
    await http()
      .get('/platform/hotels/KHONGCO/channel-terms')
      .set(auth('QTHT'))
      .expect(404);
    for (const body of [
      { channelCode: 'g2j', effectiveFrom: addDays(today, 2) },
      { ...OLD_TERMS, channelCode: 'g2j', effectiveFrom: 'mai' },
      {
        ...OLD_TERMS,
        channelCode: 'g2j',
        effectiveFrom: addDays(today, 2),
        commissionBps: 10_001,
      },
      {
        ...OLD_TERMS,
        channelCode: 'g2j',
        effectiveFrom: addDays(today, 2),
        hotelId,
      },
    ]) {
      await post(body).expect(400);
    }
    expect(await termsAudit()).toEqual(before);
    expect(await termsCount()).toBe(count);
  });

  it('nhân viên khách sạn (kể cả chủ) và người lạ bị 401, không ghi gì', async () => {
    const before = await termsAudit();
    const count = await termsCount();
    const body = {
      channelCode: 'g2j',
      effectiveFrom: addDays(today, 3),
      ...OLD_TERMS,
    };
    await http()
      .get('/platform/hotels/KSA/channel-terms')
      .set(auth('CHU'))
      .expect(401);
    await post(body, 'CHU').expect(401);
    await http().get('/platform/hotels/KSA/channel-terms').expect(401);
    await http()
      .post('/platform/hotels/KSA/channel-terms')
      .set({ Authorization: 'Bearer pa_khong-co-that' })
      .send(body)
      .expect(401);
    expect(await termsAudit()).toEqual(before);
    expect(await termsCount()).toBe(count);
  });
});
