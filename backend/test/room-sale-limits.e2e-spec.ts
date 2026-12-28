import { randomBytes } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

// Khoá tạm từng phòng và số phòng mở bán theo hạng: chỉ chặn đơn mới của app Khách.
// Hạng STANDARD có 4 phòng (S1..S4), DELUXE 1 phòng, phút dọn 0.

const PASSWORD = 'mat-khau-dung-1';
const HALF_HOUR = 30 * 60_000;
const HOUR = 2 * HALF_HOUR;
// Bước 30 phút đầu tiên cách bây giờ ít nhất 1 giờ (trong khung app Khách đặt được).
const S = Math.ceil(Date.now() / HALF_HOUR + 2) * HALF_HOUR;
const at = (hours: number) => new Date(S + hours * HOUR).toISOString();
/** Khung theo giờ, tính bằng giờ kể từ S. */
const win = (from: number, to: number) => ({
  stayType: 'hour',
  startsAt: at(from),
  endsAt: at(to),
});

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hasher: PasswordHasher;
let hotel: string;
let otherHotel: string;
let standard: string;
let deluxe: string;
let otherType: string;
let rooms: Record<string, string>;
let otherRoom: string;
const tokens: Record<string, string> = {};

let calls = 0;
const newIp = () => `10.9.${Math.floor(++calls / 250)}.${calls % 250}`;
const newDevice = () => randomBytes(32).toString('base64url');
const http = () => request(app.getHttpServer());
const auth = (who: string) => `Bearer ${tokens[who]}`;
const code = (response: request.Response) =>
  (response.body as { errorCode?: string }).errorCode;

/** Số app Khách thấy còn của hạng STANDARD. */
async function left(window = win(0, 2), type = 'standard'): Promise<number> {
  const response = await http()
    .get(`/public/hotels/${hotel}/offers`)
    .query(window)
    .set('x-forwarded-for', newIp())
    .expect(200);
  const id = type === 'standard' ? standard : deluxe;
  return (response.body as { roomTypeId: string; roomsLeft: number }[]).find(
    (o) => o.roomTypeId === id,
  )!.roomsLeft;
}

const guestHold = (window = win(0, 2), device = newDevice()) =>
  http()
    .post('/public/holds')
    .set('x-forwarded-for', newIp())
    .set('x-device-key', device)
    .send({ hotelId: hotel, roomTypeId: standard, ...window });

/** Khách giữ và xác nhận một đơn. Trả về id đơn và mã máy. */
async function guestBook(window = win(0, 2)) {
  const device = newDevice();
  const held = await guestHold(window, device).expect(201);
  const id = (held.body as { holdId: string }).holdId;
  await http()
    .post(`/public/holds/${id}/confirm`)
    .set('x-forwarded-for', newIp())
    .set('x-device-key', device)
    .send({ nickname: 'Khach' })
    .expect(200);
  return { id, device };
}

/** Quầy nhập đơn kênh (giữ chỗ rồi xác nhận). */
async function deskBook(window = win(0, 2), count = 1) {
  const held = await http()
    .post('/bookings')
    .set('Authorization', auth('LT'))
    .send({
      channelCode: 'zalo',
      rooms: Array.from({ length: count }, () => ({
        roomTypeId: standard,
        ...window,
      })),
    })
    .expect(201);
  const id = (held.body as { bookingId: string }).bookingId;
  await http()
    .post(`/bookings/${id}/confirm`)
    .set('Authorization', auth('LT'))
    .send({})
    .expect(200);
  return id;
}

const lock = (room: string, who = 'LT') =>
  http().put(`/room-locks/${room}`).set('Authorization', auth(who));
const unlock = (room: string, who = 'LT') =>
  http().delete(`/room-locks/${room}`).set('Authorization', auth(who));
const setCap = (
  body: { startsAt: string; endsAt: string; rooms: number },
  who = 'LT',
  roomTypeId = standard,
) =>
  http()
    .post('/sale-caps')
    .set('Authorization', auth(who))
    .send({ roomTypeId, ...body });
const cap = (from: number, to: number, n: number) =>
  setCap({ startsAt: at(from), endsAt: at(to), rooms: n }).expect(201);

const auditOf = async (prefix: string) =>
  (
    await pool.query<{
      action: string;
      actor_id: string;
      target_type: string;
      target_id: string;
      details: Record<string, unknown>;
    }>(
      `SELECT action, actor_id, target_type, target_id, details FROM audit_log
       WHERE hotel_id = $1 AND action LIKE $2 ORDER BY id`,
      [hotel, `${prefix}%`],
    )
  ).rows;

async function addStaff(
  hotelId: string,
  hotelCode: string,
  staffCode: string,
  role: string,
) {
  await pool.query(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     VALUES ($1, $2, $2, $3, $4, false)`,
    [hotelId, staffCode, role, await hasher.hash(PASSWORD)],
  );
  const response = await http()
    .post('/auth/login')
    .send({ hotelCode, staffCode, password: PASSWORD })
    .expect(200);
  tokens[staffCode] = (response.body as { token: string }).token;
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  delete process.env.OVERSTAY_HOLD_MINUTES;
  hasher = new PasswordHasher({ logN: 10 });
  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  app.getHttpAdapter().getInstance().set('trust proxy', true);
  await app.init();
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  await database.clear();
  const { rows: area } = await pool.query<{ id: string }>(
    `INSERT INTO areas (name, sort_order) VALUES ('Quan 1', 1)
     ON CONFLICT DO NOTHING RETURNING id`,
  );
  const areaId =
    area[0]?.id ??
    (await pool.query<{ id: string }>(`SELECT id FROM areas LIMIT 1`)).rows[0]
      .id;
  const { rows: hotels } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code, area_id, cleaning_minutes)
     VALUES ('K', 'KSK', $1, 0), ('L', 'KSL', NULL, 0) RETURNING id`,
    [areaId],
  );
  [hotel, otherHotel] = hotels.map((h) => h.id);
  const { rows: types } = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name, sort_order) VALUES
       ($1, 'STANDARD', 'Standard', 1), ($1, 'DELUXE', 'Deluxe', 2),
       ($2, 'STANDARD', 'Standard L', 1)
     RETURNING id`,
    [hotel, otherHotel],
  );
  [standard, deluxe, otherType] = types.map((t) => t.id);
  const { rows: added } = await pool.query<{ id: string; code: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES
       ($1, $2, 'S1'), ($1, $2, 'S2'), ($1, $2, 'S3'), ($1, $2, 'S4'), ($1, $3, 'D1')
     RETURNING id, code`,
    [hotel, standard, deluxe],
  );
  rooms = Object.fromEntries(added.map((r) => [r.code, r.id]));
  const { rows: other } = await pool.query<{ id: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, 'L1') RETURNING id`,
    [otherHotel, otherType],
  );
  otherRoom = other[0].id;
  await addStaff(hotel, 'KSK', 'CHU', 'owner');
  await addStaff(hotel, 'KSK', 'QL', 'manager');
  await addStaff(hotel, 'KSK', 'LT', 'receptionist');
  await addStaff(hotel, 'KSK', 'KT', 'accountant');
});

describe('khoá tạm từng phòng', () => {
  it('khoá một phòng thì app bớt 1, mở khoá bán lại ngay, có nhật ký', async () => {
    expect(await left()).toBe(4);
    const locked = await lock(rooms.S1).expect(200);
    expect(locked.body).toMatchObject({
      roomId: rooms.S1,
      roomCode: 'S1',
      roomTypeId: standard,
      locked: true,
    });
    expect(await left()).toBe(3);
    // Hạng khác không đổi.
    expect(await left(win(0, 2), 'deluxe')).toBe(1);

    const list = await http()
      .get('/room-locks')
      .set('Authorization', auth('QL'))
      .expect(200);
    expect(list.body).toEqual([
      expect.objectContaining({
        roomId: rooms.S1,
        roomCode: 'S1',
        roomTypeId: standard,
        lockedBy: expect.objectContaining({ displayName: 'LT' }),
      }),
    ]);

    await unlock(rooms.S1, 'CHU').expect(200);
    expect(await left()).toBe(4);
    const audit = await auditOf('room.');
    expect(audit.map((a) => a.action)).toEqual([
      'room.locked',
      'room.unlocked',
    ]);
    expect(audit[0]).toMatchObject({
      target_type: 'room',
      target_id: rooms.S1,
    });
  });

  it('khoá hay mở lại lần nữa thì không đổi, không ghi thêm nhật ký', async () => {
    await lock(rooms.S1).expect(200);
    await lock(rooms.S1, 'QL').expect(200);
    await unlock(rooms.S1).expect(200);
    await unlock(rooms.S1).expect(200);
    expect((await auditOf('room.')).length).toBe(2);
  });

  it('khoá hết phòng còn trống thì giữ chỗ app báo sold_out', async () => {
    await lock(rooms.S1);
    await lock(rooms.S2);
    await lock(rooms.S3);
    expect(await left()).toBe(1);
    await guestHold().expect(201);
    expect(await left()).toBe(0);
    const refused = await guestHold().expect(409);
    expect(code(refused)).toBe('sold_out');
  });

  it('không chặn quầy, đơn app đã có giữ nguyên', async () => {
    const booked = await guestBook();
    for (const room of ['S1', 'S2', 'S3', 'S4']) await lock(rooms[room]);
    expect(await left()).toBe(0);
    // Quầy vẫn thấy và bán theo tồn thật.
    const desk = await http()
      .get('/bookings/availability')
      .query({ startsAt: at(0), endsAt: at(2) })
      .set('Authorization', auth('LT'))
      .expect(200);
    expect(
      (desk.body as { roomTypeId: string; available: number }[]).find(
        (t) => t.roomTypeId === standard,
      )!.available,
    ).toBe(3);
    await deskBook();
    const mine = await http()
      .get('/public/bookings')
      .set('x-forwarded-for', newIp())
      .set('x-device-key', booked.device)
      .expect(200);
    expect((mine.body as { status: string }[])[0].status).toBe('confirmed');
  });

  it('phòng khoá đang có khách trong khung giờ thì không trừ hai lần', async () => {
    // Lượt đã xếp vào S1 trong khung giờ.
    await pool.query(
      `WITH b AS (INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'zalo') RETURNING id)
       INSERT INTO booking_rooms (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
       SELECT $1, b.id, $2, $3, 'hour', $4, $5 FROM b`,
      [hotel, standard, rooms.S1, at(0), at(2)],
    );
    expect(await left()).toBe(3);
    await lock(rooms.S1);
    expect(await left()).toBe(3);
    // Ngoài khung của lượt đó thì phòng khoá bị trừ.
    expect(await left(win(3, 5))).toBe(3);
    await lock(rooms.S2);
    expect(await left()).toBe(2);
  });

  it('kế toán không được khoá hay xem; phòng khách sạn khác là 404', async () => {
    await lock(rooms.S1, 'KT').expect(403);
    await unlock(rooms.S1, 'KT').expect(403);
    await http()
      .get('/room-locks')
      .set('Authorization', auth('KT'))
      .expect(403);
    await lock(otherRoom).expect(404);
    await unlock(otherRoom).expect(404);
    expect(await left()).toBe(4);
  });
});

const undo = (room: string, lockedAt: string, who = 'LT') =>
  http()
    .post(`/room-locks/${room}/undo`)
    .set('Authorization', auth(who))
    .send({ lockedAt });

describe('hoàn tác khoá vừa tạo', () => {
  it('khoá rồi hoàn tác bằng đúng giờ khoá trong phản hồi: app bán lại, có nhật ký undo', async () => {
    const made = await lock(rooms.S1).expect(200);
    expect(made.body).toMatchObject({ created: true, locked: true });
    expect(await left()).toBe(3);

    const back = await undo(
      rooms.S1,
      (made.body as { lockedAt: string }).lockedAt,
    ).expect(200);
    expect(back.body).toMatchObject({ roomId: rooms.S1, locked: false });
    expect(await left()).toBe(4);

    const audit = await auditOf('room.');
    expect(audit.map((a) => a.action)).toEqual([
      'room.locked',
      'room.unlocked',
    ]);
    expect(audit[1].details).toMatchObject({ undo: true, roomCode: 'S1' });
  });

  it('người khác khoá lại hoặc người khác hoàn tác thì 409, khoá còn nguyên', async () => {
    const made = await lock(rooms.S1, 'LT').expect(200);
    const lockedAt = (made.body as { lockedAt: string }).lockedAt;
    const response = await undo(rooms.S1, lockedAt, 'QL').expect(409);
    expect(response.body).toMatchObject({ message: expect.any(String) });
    expect(await left()).toBe(3);
    const audit = await auditOf('room.');
    expect(audit.map((a) => a.action)).toEqual(['room.locked']);
  });

  it('mở rồi khoá lại thì giờ khoá đổi: hoàn tác bằng giờ cũ bị 409, khoá mới còn nguyên', async () => {
    const first = await lock(rooms.S1).expect(200);
    const oldAt = (first.body as { lockedAt: string }).lockedAt;
    await unlock(rooms.S1).expect(200);
    await new Promise((resolve) => setTimeout(resolve, 5));
    await lock(rooms.S1).expect(200);

    await undo(rooms.S1, oldAt).expect(409);
    expect(await left()).toBe(3);
  });

  it('khoá đã có sẵn thì phản hồi created = false', async () => {
    await lock(rooms.S1, 'LT').expect(200);
    const again = await lock(rooms.S1, 'QL').expect(200);
    expect(again.body).toMatchObject({ created: false, locked: true });
  });

  it('kế toán hoàn tác thì 403; phòng khách sạn khác là 404', async () => {
    const made = await lock(rooms.S1).expect(200);
    const lockedAt = (made.body as { lockedAt: string }).lockedAt;
    await undo(rooms.S1, lockedAt, 'KT').expect(403);
    await undo(otherRoom, lockedAt).expect(404);
    expect(await left()).toBe(3);
  });

  it('thiếu hoặc sai giờ khoá thì 400', async () => {
    await lock(rooms.S1).expect(200);
    await http()
      .post(`/room-locks/${rooms.S1}/undo`)
      .set('Authorization', auth('LT'))
      .send({})
      .expect(400);
    await undo(rooms.S1, 'hôm qua').expect(400);
  });
});

describe('số phòng mở bán', () => {
  it('trong mốc dùng N, ngoài mốc theo mặc định', async () => {
    await cap(0, 2, 2);
    expect(await left(win(0, 2))).toBe(2);
    expect(await left(win(0, 1))).toBe(2);
    // Chạm một phần mốc thì lấy số nhỏ nhất.
    expect(await left(win(1, 3))).toBe(2);
    expect(await left(win(3, 5))).toBe(4);
    // Hạng khác không đổi.
    expect(await left(win(0, 2), 'deluxe')).toBe(1);
  });

  it('N không bao giờ làm tăng số bán được', async () => {
    await deskBook(win(0, 2), 3);
    expect(await left()).toBe(1);
    await cap(0, 2, 4);
    expect(await left()).toBe(1);
    await guestHold().expect(201);
    expect(code(await guestHold().expect(409))).toBe('sold_out');
  });

  it('chỉ đơn app tạo sau lúc nhập mới trừ N; đơn quầy không trừ N', async () => {
    await guestBook();
    expect(await left()).toBe(3);
    await cap(0, 2, 2);
    // Đơn app có trước lúc nhập không trừ lần hai.
    expect(await left()).toBe(2);
    await deskBook();
    // Đơn quầy chỉ trừ tồn thật (còn 2), không trừ N.
    expect(await left()).toBe(2);
    await guestBook();
    expect(await left()).toBe(1);
    await guestBook();
    expect(await left()).toBe(0);
    expect(code(await guestHold().expect(409))).toBe('sold_out');
  });

  it('đặt trùng: nhiều máy giữ cùng lúc khi N = 1 thì chỉ một chỗ được giữ', async () => {
    await cap(0, 2, 1);
    const results = await Promise.all(
      Array.from({ length: 6 }, () => guestHold()),
    );
    const ok = results.filter((r) => r.status === 201);
    const refused = results.filter((r) => r.status === 409);
    expect(ok.length).toBe(1);
    expect(refused.length).toBe(5);
    for (const r of refused) expect(code(r)).toBe('sold_out');
    expect(await left()).toBe(0);
  });

  it('đặt trùng: nhập N = 0 cùng lúc với giữ chỗ thì chỉ chỗ giữ xếp trước lúc nhập lọt', async () => {
    const results = await Promise.all([
      guestHold(),
      guestHold(),
      cap(0, 2, 0),
      guestHold(),
      guestHold(),
    ]);
    const holds = results.filter((_, i) => i !== 2);
    for (const r of holds) expect([201, 409]).toContain(r.status);
    const { rows } = await pool.query<{ after: number; total: number }>(
      `SELECT count(*) FILTER (WHERE b.created_at > c.created_at)::int AS after,
         count(*)::int AS total
       FROM bookings b, room_sale_caps c
       WHERE b.hotel_id = $1 AND b.device_hash IS NOT NULL AND b.status = 'held'`,
      [hotel],
    );
    // Mọi chỗ giữ còn lại đều xếp trước lúc nhập; chỗ đến sau đều bị từ chối.
    expect(rows[0].after).toBe(0);
    expect(rows[0].total).toBe(holds.filter((r) => r.status === 201).length);
    expect(await left()).toBe(0);
  });

  it('giữ chỗ hết hạn thì trả lại số', async () => {
    await cap(0, 2, 1);
    const held = await guestHold().expect(201);
    expect(await left()).toBe(0);
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [(held.body as { holdId: string }).holdId],
    );
    // Chưa ai dọn chỗ giữ quá hạn mà tra phòng đã thấy trả lại.
    expect(await left()).toBe(1);
    await guestHold().expect(201);
    expect(await left()).toBe(0);
  });

  it('khách huỷ đơn thì trả lại số', async () => {
    await cap(0, 2, 1);
    const booked = await guestBook();
    expect(await left()).toBe(0);
    await http()
      .post(`/public/bookings/${booked.id}/cancel`)
      .set('x-forwarded-for', newIp())
      .set('x-device-key', booked.device)
      .expect(200);
    expect(await left()).toBe(1);
  });

  it('đổi giờ đơn app thì N trừ theo giờ mới', async () => {
    await cap(0, 4, 2);
    const booked = await guestBook(win(0, 1));
    expect(await left(win(2, 3))).toBe(2);
    await pool.query(
      `UPDATE booking_rooms SET starts_at = $2, ends_at = $3 WHERE booking_id = $1`,
      [booked.id, at(2), at(3)],
    );
    expect(await left(win(0, 1))).toBe(2);
    expect(await left(win(2, 3))).toBe(1);
  });

  it('khoá sau lúc nhập trừ thêm khỏi N, khoá có từ trước không trừ lần hai', async () => {
    await lock(rooms.S1);
    expect(await left()).toBe(3);
    await cap(0, 2, 2);
    expect(await left()).toBe(2);
    await lock(rooms.S2);
    expect(await left()).toBe(1);
    await unlock(rooms.S2);
    expect(await left()).toBe(2);
  });

  it('ví dụ chốt: N = 4, khoá thêm 1 thì còn 3', async () => {
    await cap(0, 2, 4);
    expect(await left()).toBe(4);
    await lock(rooms.S4);
    expect(await left()).toBe(3);
  });

  it('lần nhập mới hơn thắng ở phần chồng; đơn ghép hai mốc lấy số nhỏ nhất', async () => {
    await cap(0, 2, 1);
    await cap(0, 1, 3);
    expect(await left(win(0, 1))).toBe(3);
    expect(await left(win(1, 2))).toBe(1);
    expect(await left(win(0, 2))).toBe(1);
    await guestHold(win(0, 2)).expect(201);
    expect(await left(win(0, 1))).toBe(2);
    expect(await left(win(1, 2))).toBe(0);
    expect(code(await guestHold(win(1, 2)).expect(409))).toBe('sold_out');
    await guestHold(win(0, 1)).expect(201);
  });

  it('N = 0 chặn hết đơn app trong mốc, quầy vẫn bán', async () => {
    await cap(0, 2, 0);
    expect(await left()).toBe(0);
    expect(code(await guestHold().expect(409))).toBe('sold_out');
    await deskBook();
  });
});

describe('API số phòng mở bán', () => {
  it('trả số nhập gần nhất và cho biết hôm nay đã nhập chưa', async () => {
    const before = await http()
      .get('/sale-caps')
      .set('Authorization', auth('LT'))
      .expect(200);
    const types = (
      before.body as {
        types: { roomTypeId: string; latest: unknown; enteredToday: boolean }[];
      }
    ).types;
    expect(types.map((t) => t.roomTypeId)).toEqual([standard, deluxe]);
    expect(types[0]).toMatchObject({ latest: null, enteredToday: false });
    expect(typeof (before.body as { today: string }).today).toBe('string');

    await cap(0, 2, 3);
    const created = await setCap(
      { startsAt: at(0), endsAt: at(4), rooms: 2 },
      'QL',
    ).expect(201);
    expect(created.body).toMatchObject({
      roomTypeId: standard,
      rooms: 2,
      startsAt: at(0),
      endsAt: at(4),
      createdBy: expect.objectContaining({ displayName: 'QL' }),
    });
    const after = await http()
      .get('/sale-caps')
      .set('Authorization', auth('CHU'))
      .expect(200);
    const standardRow = (
      after.body as {
        types: {
          roomTypeId: string;
          latest: { rooms: number; endsAt: string } | null;
          enteredToday: boolean;
        }[];
      }
    ).types.find((t) => t.roomTypeId === standard)!;
    expect(standardRow.enteredToday).toBe(true);
    expect(standardRow.latest).toMatchObject({ rooms: 2, endsAt: at(4) });

    const audit = await auditOf('room_type.');
    expect(audit.map((a) => a.action)).toEqual([
      'room_type.sale_cap_set',
      'room_type.sale_cap_set',
    ]);
    expect(audit[1]).toMatchObject({
      target_type: 'room_type',
      target_id: standard,
      details: { rooms: 2, startsAt: at(0), endsAt: at(4) },
    });
  });

  it('kiểm dữ liệu và quyền', async () => {
    await setCap({ startsAt: at(2), endsAt: at(1), rooms: 1 }).expect(400);
    await setCap({ startsAt: at(-10), endsAt: at(-9), rooms: 1 }).expect(400);
    await setCap({ startsAt: at(0), endsAt: at(24 * 40), rooms: 1 }).expect(
      400,
    );
    await setCap({ startsAt: at(0), endsAt: at(1), rooms: -1 }).expect(400);
    await setCap({ startsAt: at(0), endsAt: at(1), rooms: 1.5 }).expect(400);
    await setCap({ startsAt: at(0), endsAt: at(1), rooms: 1 }, 'KT').expect(
      403,
    );
    await http().get('/sale-caps').set('Authorization', auth('KT')).expect(403);
    await setCap(
      { startsAt: at(0), endsAt: at(1), rooms: 1 },
      'LT',
      otherType,
    ).expect(404);
    expect((await auditOf('room_type.')).length).toBe(0);
  });
});
