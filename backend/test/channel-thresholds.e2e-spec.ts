import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import type {
  ChannelCloseAlert,
  ChannelThreshold,
} from '../src/hotel/channel-thresholds.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

// Ngưỡng đóng kênh: nhắc đóng hạng phòng còn từ X phòng trở xuống trong 24 giờ tới.
// Khách sạn A: STANDARD 3 phòng, DELUXE 1 phòng, OLD chỉ có phòng ngừng hoạt động.

const PASSWORD = 'mat-khau-dung-1';
const LIMITS = '/hotel/channel-thresholds';
const ALERTS = '/hotel/channel-close-alerts';
const MINUTE = 60_000;
const BLOCK = 30 * MINUTE;

type Alert = Omit<ChannelCloseAlert, 'firstAt'> & { firstAt: string };

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
let standard: string;
let deluxe: string;
let typeB: string;
let rooms: Record<string, string>;
/** Đầu block đang chạy, theo giờ database. */
let current: number;
const tokens: Record<string, string> = {};
const ids: Record<string, string> = {};

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });
const block = (n: number) => new Date(current + n * BLOCK);
const put = (who: string, code: string, body: object) =>
  http().put(`${LIMITS}/${code}`).set(auth(who)).send(body);
const limit = (code: string, threshold: number | null, who = 'CHU') =>
  put(who, code, { threshold }).expect(200);
const limits = async (who = 'CHU') =>
  (await http().get(LIMITS).set(auth(who)).expect(200))
    .body as ChannelThreshold[];
const alerts = async (who = 'LT') =>
  (await http().get(ALERTS).set(auth(who)).expect(200)).body as Alert[];
const alertOf = async (type: string, who = 'LT') =>
  (await alerts(who)).find((a) => a.roomTypeId === type);

/** Đơn kênh chiếm một phòng của hạng trong [from, to). */
async function book(
  from: Date,
  to: Date,
  { type = standard, hotel = hotelA, held = '' } = {},
) {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, status, confirmed_at, hold_expires_at)
     VALUES ($1, 'g2j', $2, CASE WHEN $2 = 'confirmed' THEN now() END,
       CASE WHEN $2 = 'held' THEN now() + interval '10 minutes' END)
     RETURNING id`,
    [hotel, held ? 'held' : 'confirmed'],
  );
  await pool.query(
    `INSERT INTO booking_rooms (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
     VALUES ($1, $2, $3, 'hour', $4, $5)`,
    [hotel, rows[0].id, type, from, to],
  );
  if (held === 'overdue') {
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 minute' WHERE id = $1`,
      [rows[0].id],
    );
  }
  return rows[0].id;
}

/** Khách nhận phòng 3 giờ trước, giờ ra đã qua 10 phút, chưa trả phòng. */
async function overstay(room: string) {
  const { rows } = await pool.query<{ id: string }>(
    `WITH b AS (
       INSERT INTO bookings (hotel_id, channel_code, status, confirmed_at)
       VALUES ($1, 'g2j', 'confirmed', now()) RETURNING id
     )
     INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
     SELECT $1, b.id, $2, $3, 'hour', now() - interval '3 hours', now() - interval '10 minutes'
     FROM b RETURNING id`,
    [hotelA, standard, rooms[room]],
  );
  await pool.query(
    `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at WHERE id = $1`,
    [rows[0].id],
  );
}

const audits = async () =>
  (
    await pool.query<{ actor_id: string; target_id: string; details: object }>(
      `SELECT actor_id, target_id, details FROM audit_log
       WHERE action = 'hotel.channel_threshold_updated' ORDER BY id`,
    )
  ).rows;

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  delete process.env.OVERSTAY_HOLD_MINUTES;
  const hasher = new PasswordHasher({ logN: 10 });
  const passwordHash = await hasher.hash(PASSWORD);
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

  const { rows: hotels } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code, cleaning_minutes)
     VALUES ('A', 'KSA', 0), ('B', 'KSB', 0) RETURNING id`,
  );
  [hotelA, hotelB] = hotels.map((h) => h.id);
  const { rows: types } = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name, sort_order) VALUES
       ($1, 'STANDARD', 'Standard', 1), ($1, 'DELUXE', 'Deluxe', 2), ($1, 'OLD', 'Old', 3),
       ($2, 'STANDARD', 'Standard B', 1) RETURNING id`,
    [hotelA, hotelB],
  );
  const old = types[2].id;
  [standard, deluxe] = types.map((t) => t.id);
  typeB = types[3].id;
  const { rows: added } = await pool.query<{ id: string; code: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code, is_active) VALUES
       ($1, $2, 'S1', true), ($1, $2, 'S2', true), ($1, $2, 'S3', true),
       ($1, $3, 'D1', true), ($1, $4, 'O1', false), ($5, $6, 'B1', true)
     RETURNING id, code`,
    [hotelA, standard, deluxe, old, hotelB, typeB],
  );
  rooms = Object.fromEntries(added.map((r) => [r.code, r.id]));

  for (const [code, hotelId, hotelCode, role] of [
    ['CHU', hotelA, 'KSA', 'owner'],
    ['QL', hotelA, 'KSA', 'manager'],
    ['LT', hotelA, 'KSA', 'receptionist'],
    ['KT', hotelA, 'KSA', 'accountant'],
    ['CHUB', hotelB, 'KSB', 'owner'],
  ]) {
    const { rows: staff } = await pool.query<{ id: string }>(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false) RETURNING id`,
      [hotelId, code, role, passwordHash],
    );
    ids[code] = staff[0].id;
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

beforeEach(async () => {
  await pool.query('DELETE FROM hotel_channel_thresholds');
  await pool.query('DELETE FROM room_locks');
  await pool.query('DELETE FROM room_sale_caps');
  // Nhả tồn phòng qua trigger, không sửa số đếm bằng tay.
  await pool.query('DELETE FROM booking_rooms');
  const { rows } = await pool.query<{ ms: string }>(
    `SELECT extract(epoch FROM date_bin('30 minutes', now(), 'epoch'::timestamptz)) * 1000 AS ms`,
  );
  current = Number(rows[0].ms);
});

describe('cài đặt ngưỡng', () => {
  it('chỉ có kênh đang bật, không phải walk_in, direct, nhắn tin; mặc định null', async () => {
    await pool.query(
      `INSERT INTO channels (code, name, is_active, is_messaging) VALUES
         ('kenh_tat', 'Tat', false, false), ('kenh_nhan', 'Nhan', true, true)`,
    );
    const { rows } = await pool.query<{ code: string }>(
      `SELECT code FROM channels WHERE is_active AND NOT is_messaging
         AND code NOT IN ('direct', 'walk_in')`,
    );
    for (const who of ['CHU', 'QL', 'LT', 'KT']) {
      const list = await limits(who);
      expect(list.map((c) => c.channelCode).sort()).toEqual(
        rows.map((r) => r.code).sort(),
      );
      expect(list.every((c) => c.threshold === null)).toBe(true);
      expect(list).toContainEqual({
        channelCode: 'g2j',
        channelName: 'G2J',
        threshold: null,
      });
    }
    for (const code of [
      'kenh_tat',
      'kenh_nhan',
      'zalo',
      'direct',
      'walk_in',
      'khong_co',
    ]) {
      const response = await put('CHU', code, { threshold: 1 }).expect(404);
      expect(response.body).toMatchObject({ errorCode: 'channel_not_found' });
    }
  });

  it('chủ, quản lý sửa; riêng từng khách sạn; nhật ký chỉ khi đổi', async () => {
    const before = (await audits()).length;
    expect((await limit('g2j', 2)).body).toEqual({
      channelCode: 'g2j',
      channelName: 'G2J',
      threshold: 2,
    });
    await limit('g2j', 2);
    await limit('g2j', 0, 'QL');
    const valueOf = async (who: string) =>
      (await limits(who)).find((c) => c.channelCode === 'g2j')?.threshold;
    expect(await valueOf('LT')).toBe(0);
    expect(await valueOf('CHUB')).toBeNull();
    await limit('g2j', null);
    await limit('g2j', null);
    expect(await valueOf('LT')).toBeNull();
    const entry = (who: string, from: number | null, to: number | null) => ({
      actor_id: ids[who],
      target_id: hotelA,
      details: { channelCode: 'g2j', thresholdFrom: from, thresholdTo: to },
    });
    expect((await audits()).slice(before)).toEqual([
      entry('CHU', null, 2),
      entry('QL', 2, 0),
      entry('CHU', 0, null),
    ]);
  });

  it('sai quyền 403, chưa đăng nhập 401, sai dữ liệu 400', async () => {
    for (const who of ['LT', 'KT']) {
      await put(who, 'g2j', { threshold: 1 }).expect(403);
    }
    await http().get(LIMITS).expect(401);
    await http().get(ALERTS).expect(401);
    await http().put(`${LIMITS}/g2j`).send({ threshold: 1 }).expect(401);
    await http().get(ALERTS).set(auth('KT')).expect(403);
    for (const who of ['CHU', 'QL', 'LT']) await alerts(who);
    for (const body of [
      {},
      { threshold: -1 },
      { threshold: 1001 },
      { threshold: 1.5 },
      { threshold: 1, hotelId: hotelB },
    ]) {
      await put('CHU', 'g2j', body).expect(400);
    }
  });

  it('database chặn kênh hệ thống và số ngoài khoảng', async () => {
    const insert = (code: string, n: number) =>
      pool.query(
        `INSERT INTO hotel_channel_thresholds (hotel_id, channel_code, threshold)
         VALUES ($1, $2, $3)`,
        [hotelA, code, n],
      );
    await expect(insert('direct', 1)).rejects.toMatchObject({
      constraint: 'hotel_channel_thresholds_not_system',
    });
    await expect(insert('g2j', 1001)).rejects.toMatchObject({
      constraint: 'hotel_channel_thresholds_range',
    });
  });
});

describe('nhắc đóng kênh', () => {
  it('chưa đặt ngưỡng thì không nhắc, kể cả khi hết phòng', async () => {
    await book(block(2), block(4), { type: deluxe });
    expect(await alerts()).toEqual([]);
  });

  it('chạm đúng ngưỡng mới nhắc; đủ trường; hạng không có phòng hoạt động thì bỏ', async () => {
    await limit('g2j', 1);
    // DELUXE có 1 phòng: còn 1 <= 1 ngay từ block đang chạy. OLD không hiện.
    let list = await alerts();
    expect(list.map((a) => a.roomTypeCode)).toEqual(['DELUXE']);
    await book(block(4), block(6));
    expect(await alertOf(standard)).toBeUndefined();
    await book(block(5), block(6));
    list = await alerts();
    expect(list.map((a) => a.roomTypeCode)).toEqual(['STANDARD', 'DELUXE']);
    expect(list[0]).toEqual({
      roomTypeId: standard,
      roomTypeCode: 'STANDARD',
      roomTypeName: 'Standard',
      roomsLeft: 1,
      firstAt: block(5).toISOString(),
      channels: [{ channelCode: 'g2j', channelName: 'G2J', threshold: 1 }],
    });
  });

  it('nhiều kênh: chỉ kê kênh đã chạm, firstAt theo ngưỡng cao nhất; bỏ kênh đã tắt', async () => {
    await pool.query(
      `INSERT INTO channels (code, name) VALUES ('kenh_a', 'A'), ('kenh_b', 'B')`,
    );
    await limit('g2j', 0);
    await limit('kenh_a', 2);
    await limit('kenh_b', 1);
    await book(block(3), block(8));
    await book(block(6), block(8));
    const alert = (await alertOf(standard))!;
    expect(alert.roomsLeft).toBe(1);
    expect(alert.firstAt).toBe(block(3).toISOString());
    expect(alert.channels.map((c) => c.channelCode)).toEqual([
      'kenh_a',
      'kenh_b',
    ]);
    await pool.query(
      `UPDATE channels SET is_active = false WHERE code = 'kenh_a'`,
    );
    const after = (await alertOf(standard))!;
    expect(after.channels.map((c) => c.channelCode)).toEqual(['kenh_b']);
    expect(after.firstAt).toBe(block(6).toISOString());
  });

  it('chỉ nhìn 24 giờ tới', async () => {
    await limit('g2j', 2);
    // block(49) bắt đầu sau mốc 24 giờ dù đang ở đâu trong block hiện tại.
    await book(block(50), block(52));
    expect(await alertOf(standard)).toBeUndefined();
    await book(block(47), block(48));
    expect(await alertOf(standard)).toMatchObject({
      roomsLeft: 2,
      firstAt: block(47).toISOString(),
    });
  });

  it('chỗ đang giữ thì tính, giữ quá hạn thì không, và không ghi gì khi đọc', async () => {
    await limit('g2j', 2);
    const overdue = await book(block(4), block(6), { held: 'overdue' });
    const snapshot = async () =>
      (
        await pool.query(
          `SELECT (SELECT json_agg(a ORDER BY a.room_type_id, a.block_start) FROM room_availability a) AS stock,
             (SELECT json_agg(b ORDER BY b.id) FROM bookings b) AS bookings,
             (SELECT count(*) FROM outbox_events) AS outbox,
             (SELECT count(*) FROM audit_log) AS audit`,
        )
      ).rows[0] as unknown;
    const before = await snapshot();
    expect(await alertOf(standard)).toBeUndefined();
    expect(await snapshot()).toEqual(before);
    const { rows } = await pool.query(
      'SELECT status FROM bookings WHERE id = $1',
      [overdue],
    );
    expect(rows).toEqual([{ status: 'held' }]);
    await book(block(4), block(6), { held: 'active' });
    expect((await alertOf(standard))?.roomsLeft).toBe(2);
  });

  it('khách ở quá giờ làm bớt một phòng', async () => {
    await limit('g2j', 2);
    expect(await alertOf(standard)).toBeUndefined();
    await overstay('S1');
    expect((await alertOf(standard))?.roomsLeft).toBe(2);
  });

  it('khoá tạm phòng và số mở bán chỉ chặn app Khách, không làm nhắc', async () => {
    await limit('g2j', 2);
    await pool.query(
      'INSERT INTO room_locks (room_id, hotel_id) VALUES ($1, $2)',
      [rooms.S1, hotelA],
    );
    await pool.query(
      `INSERT INTO room_sale_caps (hotel_id, room_type_id, period, rooms)
       VALUES ($1, $2, tstzrange($3, $4), 0)`,
      [hotelA, standard, block(0), block(48)],
    );
    expect(await alertOf(standard)).toBeUndefined();
  });

  it('khớp GET /bookings/availability khi có đủ loại chiếm phòng', async () => {
    await limit('g2j', 1000);
    await overstay('S1');
    await book(block(1), block(3));
    await book(block(2), block(4), { held: 'active' });
    await book(block(1), block(4), { held: 'overdue' });
    // Đọc nhắc trước: tra phòng của nhân viên sẽ nhả chỗ giữ quá hạn.
    const alert = (await alertOf(standard))!;
    const response = await http()
      .get('/bookings/availability')
      .query({
        startsAt: block(1).toISOString(),
        endsAt: block(20).toISOString(),
      })
      .set(auth('LT'))
      .expect(200);
    const staff = (
      response.body as { roomTypeId: string; available: number }[]
    ).find((t) => t.roomTypeId === standard)!;
    expect(alert.roomsLeft).toBe(staff.available);
    expect((await alertOf(standard))!.roomsLeft).toBe(staff.available);
  });

  it('không thấy hạng, ngưỡng hay đơn của khách sạn khác', async () => {
    await limit('g2j', 0);
    await book(block(2), block(4), { type: typeB, hotel: hotelB });
    expect(await alerts('CHUB')).toEqual([]);
    expect(await alerts()).toEqual([]);
    await limit('g2j', 0, 'CHUB');
    expect((await alerts('CHUB')).map((a) => a.roomTypeId)).toEqual([typeB]);
    expect(await alerts()).toEqual([]);
  });
});
