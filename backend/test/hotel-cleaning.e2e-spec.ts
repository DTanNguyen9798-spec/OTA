import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
const tokens: Partial<Record<string, string>> = {};
const ids: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const as = (who: string) => ({
  get: () =>
    http().get('/hotel/cleaning').set('Authorization', `Bearer ${tokens[who]}`),
  patch: (body: object) =>
    http()
      .patch('/hotel/cleaning')
      .set('Authorization', `Bearer ${tokens[who]}`)
      .send(body),
});
const auditOf = async (hotelId: string) =>
  (
    await pool.query<{
      action: string;
      actor_id: string;
      target_id: string;
      details: object;
    }>(
      `SELECT action, actor_id, target_id, details FROM audit_log
       WHERE hotel_id = $1 AND action LIKE 'hotel.%' ORDER BY id`,
      [hotelId],
    )
  ).rows;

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
    ['CHUB', hotelB, 'KSB', 'owner'],
  ];
  for (const [code, hotelId, hotelCode, role] of staff) {
    const { rows: added } = await pool.query<{ id: string }>(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false) RETURNING id`,
      [hotelId, code, role, passwordHash],
    );
    ids[code] = added[0].id;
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

// Ngày đã qua, giờ Việt Nam.
const at = (time: string) => `2026-01-10 ${time}+07`;

/** Một lượt ở hạng STANDARD, phòng 101, không truyền phút dọn (lấy theo khách sạn). */
async function stay(from: string, to: string) {
  const { rows: booking } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, status, hold_expires_at)
     VALUES ($1, 'zalo', 'confirmed', now() + interval '10 minutes') RETURNING id`,
    [hotelA],
  );
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
     VALUES ($1, $2, $3, $4, 'hour', $5, $6) RETURNING id`,
    [hotelA, booking[0].id, typeId, roomId, at(from), at(to)],
  );
  return rows[0].id;
}
const snapshot = async (id: string) =>
  (
    await pool.query<{ cleaning_minutes: number; occupied: string }>(
      `SELECT cleaning_minutes, occupied::text FROM booking_rooms WHERE id = $1`,
      [id],
    )
  ).rows[0];
const bookedBlocks = async () =>
  (
    await pool.query<{ n: number }>(
      `SELECT coalesce(sum(booked), 0)::int AS n FROM room_availability
       WHERE room_type_id = $1`,
      [typeId],
    )
  ).rows[0].n;

let typeId: string;
let roomId: string;

describe('GET /hotel/cleaning', () => {
  it('khách sạn chưa cài thì 0 phút, mọi vai trò xem được', async () => {
    for (const who of ['CHU', 'QL', 'LT', 'KT']) {
      expect((await as(who).get().expect(200)).body).toEqual({
        cleaningMinutes: 0,
      });
    }
  });

  it('chưa đăng nhập thì 401', async () => {
    await http().get('/hotel/cleaning').expect(401);
  });
});

describe('PATCH /hotel/cleaning', () => {
  it('chủ và quản lý sửa được, chỉ khách sạn của mình, có nhật ký', async () => {
    expect(
      (await as('CHU').patch({ cleaningMinutes: 20 }).expect(200)).body,
    ).toEqual({ cleaningMinutes: 20 });
    await as('QL').patch({ cleaningMinutes: 15 }).expect(200);
    expect((await as('LT').get().expect(200)).body).toEqual({
      cleaningMinutes: 15,
    });
    expect((await as('CHUB').get().expect(200)).body).toEqual({
      cleaningMinutes: 0,
    });

    // Gửi lại y hệt: không đổi gì thì không ghi nhật ký.
    await as('QL').patch({ cleaningMinutes: 15 }).expect(200);
    expect(await auditOf(hotelA)).toEqual([
      {
        action: 'hotel.cleaning_minutes_updated',
        actor_id: ids.CHU,
        target_id: hotelA,
        details: { cleaningMinutesFrom: 0, cleaningMinutesTo: 20 },
      },
      {
        action: 'hotel.cleaning_minutes_updated',
        actor_id: ids.QL,
        target_id: hotelA,
        details: { cleaningMinutesFrom: 20, cleaningMinutesTo: 15 },
      },
    ]);
    expect(await auditOf(hotelB)).toEqual([]);
  });

  it('lễ tân và kế toán không sửa được', async () => {
    for (const who of ['LT', 'KT']) {
      await as(who).patch({ cleaningMinutes: 5 }).expect(403);
    }
    await http()
      .patch('/hotel/cleaning')
      .send({ cleaningMinutes: 5 })
      .expect(401);
  });

  it('giá trị ngoài khoảng thì 400, không đổi gì', async () => {
    const before = (await as('CHU').get()).body as object;
    for (const body of [
      {},
      { cleaningMinutes: -1 },
      { cleaningMinutes: 1441 },
      { cleaningMinutes: 7.5 },
      { cleaningMinutes: '30' },
      { cleaningMinutes: null },
      { cleaningMinutes: 10, hotelId: hotelB },
    ]) {
      await as('CHU').patch(body).expect(400);
    }
    expect((await as('CHU').get()).body).toEqual(before);
  });

  it('giá trị biên hợp lệ', async () => {
    await as('CHU').patch({ cleaningMinutes: 1440 }).expect(200);
    await as('CHU').patch({ cleaningMinutes: 0 }).expect(200);
    expect((await as('CHU').get()).body).toEqual({ cleaningMinutes: 0 });
  });
});

describe('ảnh hưởng tới lượt ở đã có', () => {
  beforeAll(async () => {
    const { rows: type } = await pool.query<{ id: string }>(
      `INSERT INTO room_types (hotel_id, code, name)
       VALUES ($1, 'STANDARD', 'Standard') RETURNING id`,
      [hotelA],
    );
    typeId = type[0].id;
    const { rows: room } = await pool.query<{ id: string }>(
      `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, '101') RETURNING id`,
      [hotelA, typeId],
    );
    roomId = room[0].id;
  });

  it('lượt cũ giữ phút dọn đã chụp, lượt mới lấy giá trị mới', async () => {
    await as('CHU').patch({ cleaningMinutes: 0 }).expect(200);
    const old = await stay('14:00', '16:00');
    const before = await snapshot(old);
    const blocks = await bookedBlocks();

    await as('CHU').patch({ cleaningMinutes: 30 }).expect(200);
    expect(await snapshot(old)).toEqual(before);
    expect(before.cleaning_minutes).toBe(0);
    expect(await bookedBlocks()).toBe(blocks);

    // Lượt cũ không có phút dọn nên phòng nhận khách ngay lúc 16:00.
    const next = await stay('16:00', '18:00');
    expect((await snapshot(next)).cleaning_minutes).toBe(30);
    // Lượt mới chiếm thêm 30 phút sau giờ ra.
    await expect(stay('18:15', '19:00')).rejects.toMatchObject({
      code: '23P01',
    });
    await stay('18:30', '19:00');
  });
});
