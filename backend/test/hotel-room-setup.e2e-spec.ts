import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { BookingService } from '../src/booking/booking.service.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let bookings: BookingService;
let hotelA: string;
let hotelB: string;
const tokens: Record<string, string> = {};
const ids: Record<string, string> = {};

const http = () => request(app.getHttpServer());
const post = (who: string, path: string, body: object) =>
  http().post(path).set('Authorization', `Bearer ${tokens[who]}`).send(body);
const addType = (who: string, body: object) =>
  post(who, '/hotel/room-types', body);
const addRoom = (who: string, body: object) => post(who, '/hotel/rooms', body);

const newType = async (code: string, who = 'CHU') =>
  (
    (await addType(who, { code, name: code }).expect(201)).body as {
      id: string;
    }
  ).id;

const at = (time: string) => new Date(`2027-01-10T${time}:00+07:00`);
const hold = (roomTypeId: string, from = '14:00', to = '16:00') =>
  bookings.hold(
    { hotelId: hotelA, staffId: ids.LT },
    {
      channelCode: 'direct',
      rooms: [
        {
          roomTypeId,
          stayType: 'hour' as const,
          startsAt: at(from),
          endsAt: at(to),
        },
      ],
    },
  );
const stock = async (roomTypeId: string) =>
  (
    await pool.query<{ total_rooms: number; held: number }>(
      `SELECT DISTINCT total_rooms, held FROM room_availability
       WHERE room_type_id = $1 AND held > 0`,
      [roomTypeId],
    )
  ).rows;
const countRooms = async (roomTypeId: string) =>
  (
    await pool.query<{ n: number }>(
      'SELECT count(*)::int AS n FROM rooms WHERE room_type_id = $1',
      [roomTypeId],
    )
  ).rows[0].n;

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
  bookings = app.get(BookingService, { strict: false });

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

describe('POST /hotel/room-types', () => {
  it('chủ, quản lý thêm được; hạng mới xếp cuối; trùng mã 409; khách sạn khác dùng lại mã được', async () => {
    const first = await addType('CHU', { code: 'std', name: 'Std' }).expect(
      201,
    );
    expect(first.body).toEqual({
      id: expect.any(String) as string,
      code: 'STD',
      name: 'Std',
      sortOrder: 1,
    });
    const second = await addType('QL', { code: 'DLX', name: 'Dlx' });
    expect(second.status).toBe(201);
    expect(second.body).toMatchObject({ sortOrder: 2 });

    const again = await addType('CHU', { code: 'STD', name: 'Khac' });
    expect(again.status).toBe(409);
    expect(again.body).toMatchObject({ errorCode: 'room_type_code_taken' });
    await addType('CHUB', { code: 'STD', name: 'Std B' }).expect(201);

    const { rows } = await pool.query(
      `SELECT actor_id, target_id, details FROM audit_log
       WHERE hotel_id = $1 AND action = 'room_type.created' ORDER BY id`,
      [hotelA],
    );
    expect(rows).toEqual([
      {
        actor_id: ids.CHU,
        target_id: (first.body as { id: string }).id,
        details: { code: 'STD', name: 'Std' },
      },
      {
        actor_id: ids.QL,
        target_id: (second.body as { id: string }).id,
        details: { code: 'DLX', name: 'Dlx' },
      },
    ]);
  });

  it('lễ tân, kế toán 403; chưa đăng nhập 401; sai dạng 400', async () => {
    const body = { code: 'CAM', name: 'Cam' };
    for (const who of ['LT', 'KT']) await addType(who, body).expect(403);
    await http().post('/hotel/room-types').send(body).expect(401);
    await addType('CHU', { ...body, hotelId: hotelB }).expect(400);
  });
});

describe('PATCH /hotel/room-types/:id', () => {
  const rename = (who: string, id: string, body: object) =>
    http()
      .patch(`/hotel/room-types/${id}`)
      .set('Authorization', `Bearer ${tokens[who]}`)
      .send(body);

  it('đổi tên, giữ mã và thứ tự; chỗ đang giữ không đổi; chỉ ghi nhật ký khi đổi thật', async () => {
    const type = await newType('TEN');
    await addRoom('CHU', { roomTypeId: type, code: 'TEN1' }).expect(201);
    await hold(type);
    for (const who of ['QL', 'CHU']) {
      const res = await rename(who, type, { name: ' Tên mới ' }).expect(200);
      expect(res.body).toEqual({
        id: type,
        code: 'TEN',
        name: 'Tên mới',
        sortOrder: expect.any(Number) as number,
      });
    }
    expect(await stock(type)).toEqual([{ total_rooms: 1, held: 1 }]);
    const { rows } = await pool.query(
      `SELECT actor_id, details FROM audit_log
       WHERE target_id = $1 AND action = 'room_type.updated'`,
      [type],
    );
    expect(rows).toEqual([
      { actor_id: ids.QL, details: { nameFrom: 'TEN', nameTo: 'Tên mới' } },
    ]);
  });

  it('phân quyền, khách sạn khác 404, sai dạng 400', async () => {
    const type = await newType('TENPQ');
    const body = { name: 'Khac' };
    for (const who of ['LT', 'KT']) await rename(who, type, body).expect(403);
    await http().patch(`/hotel/room-types/${type}`).send(body).expect(401);
    await rename('CHUB', type, body).expect(404);
    await rename('CHU', 'x', body).expect(400);
    await rename('CHU', type, { ...body, code: 'KHAC' }).expect(400);
    const { rows } = await pool.query(
      'SELECT code, name FROM room_types WHERE id = $1',
      [type],
    );
    expect(rows).toEqual([{ code: 'TENPQ', name: 'TENPQ' }]);
  });
});

describe('POST /hotel/rooms', () => {
  it('phân quyền, hạng khách sạn khác 404, trùng mã 409 kể cả phòng đang ngừng', async () => {
    const type = await newType('PQ');
    const typeB = await newType('PQ', 'CHUB');
    const body = { roomTypeId: type, code: 'p1' };
    for (const who of ['LT', 'KT']) await addRoom(who, body).expect(403);
    await http().post('/hotel/rooms').send(body).expect(401);
    await addRoom('CHU', { ...body, roomTypeId: typeB }).expect(404);
    expect(await countRooms(type)).toBe(0);

    const created = await addRoom('QL', body).expect(201);
    expect(created.body).toEqual({
      id: expect.any(String) as string,
      roomTypeId: type,
      code: 'P1',
      isActive: true,
    });
    await pool.query(`UPDATE rooms SET is_active = false WHERE id = $1`, [
      (created.body as { id: string }).id,
    ]);
    const again = await addRoom('CHU', body).expect(409);
    expect(again.body).toMatchObject({ errorCode: 'room_code_taken' });
    expect(await countRooms(type)).toBe(1);
    await addRoom('CHUB', { roomTypeId: typeB, code: 'P1' }).expect(201);
  });

  it('hạng chưa có phòng thì không giữ được; thêm phòng thì bán thêm đúng một, không hơn', async () => {
    const type = await newType('TON');
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });

    await addRoom('CHU', { roomTypeId: type, code: 'T1' }).expect(201);
    await hold(type);
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });

    // Block đã có sẵn trong room_availability: tổng phòng phải tăng, chỗ đang giữ giữ nguyên.
    await addRoom('CHU', { roomTypeId: type, code: 'T2' }).expect(201);
    expect(await stock(type)).toEqual([{ total_rooms: 2, held: 1 }]);
    await hold(type);
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });
    expect(await stock(type)).toEqual([{ total_rooms: 2, held: 2 }]);
  });

  it('chỗ giữ hết hạn rồi mới thêm phòng: nhả đúng chỗ, không bán vượt', async () => {
    const type = await newType('HAN');
    await addRoom('CHU', { roomTypeId: type, code: 'H1' }).expect(201);
    const { bookingId } = await hold(type);
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [bookingId],
    );
    await addRoom('CHU', { roomTypeId: type, code: 'H2' }).expect(201);
    await hold(type);
    await hold(type);
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });
    expect(await stock(type)).toEqual([{ total_rooms: 2, held: 2 }]);
  });

  it('thêm phòng đúng lúc nhiều người giữ chỗ: không bán vượt, tổng phòng không lệch', async () => {
    const type = await newType('DUA');
    await addRoom('CHU', { roomTypeId: type, code: 'D0' }).expect(201);
    const [added, held] = await Promise.all([
      Promise.all(
        ['D1', 'D2', 'D3'].map((code) =>
          addRoom('CHU', { roomTypeId: type, code }).then((r) => r.status),
        ),
      ),
      Promise.allSettled(Array.from({ length: 15 }, () => hold(type))),
    ]);
    expect(added).toEqual([201, 201, 201]);
    const won = held.filter((r) => r.status === 'fulfilled').length;
    expect(won).toBeGreaterThanOrEqual(1);
    expect(won).toBeLessThanOrEqual(4);
    expect(await stock(type)).toEqual([{ total_rooms: 4, held: won }]);

    // Phần còn lại bán được đúng tới 4.
    for (let i = won; i < 4; i++) await hold(type);
    await expect(hold(type)).rejects.toMatchObject({ status: 409 });
  });

  it('hai người thêm cùng mã một lúc: chỉ một phòng được tạo', async () => {
    const type = await newType('TRUNG');
    const statuses = await Promise.all(
      ['CHU', 'QL'].map((who) =>
        addRoom(who, { roomTypeId: type, code: 'X1' }).then((r) => r.status),
      ),
    );
    expect(statuses.sort((a, b) => a - b)).toEqual([201, 409]);
    expect(await countRooms(type)).toBe(1);
  });
});
