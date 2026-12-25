// Câu 101 (A) và 103 (A): phút dọn tính từ lúc trả thật khi khách trả muộn; vướng lượt kế tiếp
// hay hết hạng thì vẫn trả được và báo dọn gấp. Nhắc "Chưa dọn" tới khi bấm "Đã dọn xong",
// chỉ để nhắc: phòng vẫn bán, xếp, nhận khách được.
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const CLEANING = 30;

interface Hotel {
  id: string;
  staff: Record<string, string>;
  tokens: Record<string, string>;
  types: Record<string, string>;
  rooms: Record<string, string>;
}

interface RoomCleaningView {
  bookingRoomId: string;
  vacatedAt: string;
  rush: boolean;
}

interface RoomView {
  roomId: string;
  code: string;
  cleaning: RoomCleaningView | null;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let a: Hotel;
let b: Hotel;
let passwordHash: string;

const ago = (minutes: number) => new Date(Date.now() - minutes * 60_000);
const later = (minutes: number) => new Date(Date.now() + minutes * 60_000);

const post = (token: string | undefined, path: string, body?: object) => {
  const call = request(app.getHttpServer()).post(path);
  if (token) call.set('Authorization', `Bearer ${token}`);
  return body ? call.send(body) : call;
};
const checkOut = (hotel: Hotel, stayId: string, token = hotel.tokens.LT) =>
  post(token, `/booking-rooms/${stayId}/check-out`);
const cleaned = (
  hotel: Hotel,
  room: string,
  bookingRoomId: string,
  token = hotel.tokens.LT,
) =>
  post(token, `/rooms/${hotel.rooms[room]}/cleaned`, {
    bookingRoomId,
  });

async function roomsView(hotel: Hotel): Promise<Record<string, RoomView>> {
  const response = await request(app.getHttpServer())
    .get('/rooms')
    .set('Authorization', `Bearer ${hotel.tokens.LT}`)
    .expect(200);
  return Object.fromEntries(
    (response.body as RoomView[]).map((room) => [room.code, room]),
  );
}

/** Lượt ghi thẳng vào database (bỏ qua kiểm tra của code), `reserved`. */
async function insertStay(
  hotel: Hotel,
  from: Date,
  to: Date,
  { room, type = 'STANDARD' }: { room?: string; type?: string } = {},
) {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, confirmed_at, guest_nickname)
     VALUES ($1, 'zalo', $2, 'Khach') RETURNING id`,
    [hotel.id, new Date(from.getTime() - 3_600_000)],
  );
  const { rows: stays } = await pool.query<{ id: string }>(
    `INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
     VALUES ($1, $2, $3, $4, 'hour', $5, $6) RETURNING id`,
    [
      hotel.id,
      rows[0].id,
      hotel.types[type],
      room ? hotel.rooms[room] : null,
      from,
      to,
    ],
  );
  return { bookingId: rows[0].id, stayId: stays[0].id };
}

/** Khách đã nhận phòng `room` lúc `from`, giờ ra hẹn `to` (có thể đã qua: khách quá giờ). */
async function guestIn(hotel: Hotel, room: string, from: Date, to: Date) {
  const stay = await insertStay(hotel, from, to, { room });
  await pool.query(
    `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at WHERE id = $1`,
    [stay.stayId],
  );
  return stay;
}

const stayRow = async (stayId: string) =>
  (
    await pool.query<{
      status: string;
      checkedOutAt: Date | null;
      occupiedUntil: Date;
      cleanAfterCheckout: boolean;
    }>(
      `SELECT status, checked_out_at AS "checkedOutAt",
         upper(occupied) AS "occupiedUntil", clean_after_checkout AS "cleanAfterCheckout"
       FROM booking_rooms WHERE id = $1`,
      [stayId],
    )
  ).rows[0];

const cleanedAudits = async (hotel: Hotel) =>
  (
    await pool.query<{ actor_id: string; target_id: string; details: object }>(
      `SELECT actor_id, target_id, details FROM audit_log
       WHERE action = 'room.cleaned' AND hotel_id = $1 ORDER BY id`,
      [hotel.id],
    )
  ).rows;

const minutesBetween = (from: Date, to: Date) =>
  (to.getTime() - from.getTime()) / 60_000;

/** Số đếm tồn phòng phải khớp với tính lại từ đầu, và không block nào vượt số phòng. */
async function expectInventoryExact() {
  const { rows } = await pool.query(
    `WITH real AS (
       SELECT COALESCE(r.room_type_id, br.room_type_id) AS t, b AS block,
         count(DISTINCT COALESCE(br.room_id, br.id)) AS n
       FROM booking_rooms br LEFT JOIN rooms r ON r.id = br.room_id,
         blocks_of(br.occupied) AS b
       WHERE br.status IN ('reserved', 'checked_in', 'checked_out')
       GROUP BY 1, 2
     )
     SELECT * FROM real FULL JOIN room_availability a
       ON a.room_type_id = real.t AND a.block_start = real.block
     WHERE COALESCE(real.n, 0) <> COALESCE(a.booked + a.held, 0)`,
  );
  expect(rows).toEqual([]);
  const { rows: over } = await pool.query(
    `SELECT 1 FROM room_availability
     WHERE booked + held + blocked > total_rooms
       AND block_start >= date_bin('30 minutes', now(), 'epoch'::timestamptz)`,
  );
  expect(over).toEqual([]);
}

/** Không phòng nào có hai lượt chồng giờ (ràng buộc của database, kiểm lại cho chắc). */
async function expectNoOverlap() {
  const { rows } = await pool.query(
    `SELECT 1 FROM booking_rooms x JOIN booking_rooms y
       ON x.room_id = y.room_id AND x.id < y.id AND x.occupied && y.occupied
     WHERE x.status IN ('reserved', 'checked_in', 'checked_out')
       AND y.status IN ('reserved', 'checked_in', 'checked_out')`,
  );
  expect(rows).toEqual([]);
}

async function addHotel(code: string, passwordHash: string): Promise<Hotel> {
  const { rows } = await pool.query<{ id: string }>(
    'INSERT INTO hotels (name, code, cleaning_minutes) VALUES ($1, $1, $2) RETURNING id',
    [code, CLEANING],
  );
  const id = rows[0].id;
  const staff = await pool.query<{ id: string; code: string }>(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     SELECT $1, c, c, r, $2, false FROM (VALUES
       ('CHU', 'owner'), ('QL', 'manager'), ('LT', 'receptionist'), ('LT2', 'receptionist'),
       ('KT', 'accountant')
     ) AS t (c, r) RETURNING id, code`,
    [id, passwordHash],
  );
  const types = await pool.query<{ id: string; code: string }>(
    `INSERT INTO room_types (hotel_id, code, name)
     VALUES ($1, 'STANDARD', 'Standard'), ($1, 'DELUXE', 'Deluxe') RETURNING id, code`,
    [id],
  );
  const typeIds = Object.fromEntries(types.rows.map((r) => [r.code, r.id]));
  const rooms = await pool.query<{ id: string; code: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     VALUES ($1, $2, '102'), ($1, $2, '202'), ($1, $3, '101') RETURNING id, code`,
    [id, typeIds.STANDARD, typeIds.DELUXE],
  );
  const tokens: Record<string, string> = {};
  for (const staffCode of ['CHU', 'QL', 'LT', 'LT2', 'KT']) {
    const response = await request(app.getHttpServer())
      .post('/auth/login')
      .send({ hotelCode: code, staffCode, password: PASSWORD })
      .expect(200);
    tokens[staffCode] = (response.body as { token: string }).token;
  }
  return {
    id,
    staff: Object.fromEntries(staff.rows.map((r) => [r.code, r.id])),
    tokens,
    types: typeIds,
    rooms: Object.fromEntries(rooms.rows.map((r) => [r.code, r.id])),
  };
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const { AppModule } = await import('../src/app.module.js');
  const hasher = new PasswordHasher({ logN: 10 });
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();
  passwordHash = await hasher.hash(PASSWORD);
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

// Mỗi test một bộ khách sạn mới: lượt đang ở không huỷ được để dọn giữa các test.
beforeEach(async () => {
  await database.clear();
  a = await addHotel('KSA', passwordHash);
  b = await addHotel('KSB', passwordHash);
}, 30_000);

describe('Trả muộn: phút dọn từ lúc trả thật (câu 103: A)', () => {
  it('không vướng gì: giữ đủ phút dọn sau lúc trả, giờ trả (kỳ đối soát) là giờ bấm thật', async () => {
    const stay = await guestIn(a, '102', ago(180), ago(60));
    const response = await checkOut(a, stay.stayId).expect(200);
    expect(response.body).toMatchObject({
      status: 'checked_out',
      cleaningRush: false,
    });
    const row = await stayRow(stay.stayId);
    expect(row.cleanAfterCheckout).toBe(true);
    expect(
      Math.abs(minutesBetween(new Date(), row.checkedOutAt!)),
    ).toBeLessThan(1);
    expect(minutesBetween(row.checkedOutAt!, row.occupiedUntil)).toBeCloseTo(
      CLEANING,
      5,
    );
    // Phòng chưa bán lại được ngay lúc trả: tra phòng trống còn 1 phòng STANDARD (202).
    const free = await request(app.getHttpServer())
      .get('/bookings/availability')
      .query({
        startsAt: later(1).toISOString(),
        endsAt: later(20).toISOString(),
      })
      .set('Authorization', `Bearer ${a.tokens.LT}`)
      .expect(200);
    const standard = (
      free.body as { roomTypeId: string; available: number }[]
    ).find((t) => t.roomTypeId === a.types.STANDARD);
    expect(standard?.available).toBe(1);
    await expectInventoryExact();
    await expectNoOverlap();
  });

  it('vướng lượt kế tiếp đã xếp vào phòng: vẫn trả được, phút dọn như cũ, báo dọn gấp', async () => {
    const stay = await guestIn(a, '102', ago(180), ago(60));
    const next = await insertStay(a, later(5), later(65), { room: '102' });
    const response = await checkOut(a, stay.stayId).expect(200);
    expect(response.body).toMatchObject({
      status: 'checked_out',
      cleaningRush: true,
    });
    const row = await stayRow(stay.stayId);
    expect(row.status).toBe('checked_out');
    expect(row.cleanAfterCheckout).toBe(false);
    // Như trước câu 103: phút dọn từ giờ ra hẹn.
    expect(minutesBetween(ago(60), row.occupiedUntil)).toBeCloseTo(CLEANING, 0);
    expect(
      Math.abs(minutesBetween(new Date(), row.checkedOutAt!)),
    ).toBeLessThan(1);
    expect((await stayRow(next.stayId)).status).toBe('reserved');
    const view = await roomsView(a);
    expect(view['102'].cleaning).toMatchObject({
      bookingRoomId: stay.stayId,
      rush: true,
    });
    await expectInventoryExact();
    await expectNoOverlap();
  });

  it('hạng đã kín ở giờ dọn: vẫn trả được, báo dọn gấp, không bán vượt', async () => {
    const stay = await guestIn(a, '102', ago(180), ago(60));
    // Ghi thẳng database (bỏ qua kiểm khách quá giờ của code): 202 và một lượt chưa xếp phòng
    // chiếm hết STANDARD từ bây giờ.
    await insertStay(a, ago(5), later(90), { room: '202' });
    await insertStay(a, ago(5), later(90));
    const response = await checkOut(a, stay.stayId).expect(200);
    expect(response.body).toMatchObject({ cleaningRush: true });
    expect((await stayRow(stay.stayId)).cleanAfterCheckout).toBe(false);
    await expectInventoryExact();
    await expectNoOverlap();
  });

  it('trả sớm: như cũ, phút dọn từ lúc trả thật, không dọn gấp', async () => {
    const stay = await guestIn(a, '102', ago(30), later(90));
    const response = await checkOut(a, stay.stayId).expect(200);
    expect(response.body).toMatchObject({ cleaningRush: false });
    const row = await stayRow(stay.stayId);
    expect(minutesBetween(row.checkedOutAt!, row.occupiedUntil)).toBeCloseTo(
      CLEANING,
      5,
    );
    await expectInventoryExact();
  });

  it('bấm trả hai lần: lần sau trả đúng trạng thái, không đổi khoảng chiếm', async () => {
    const stay = await guestIn(a, '102', ago(180), ago(60));
    await checkOut(a, stay.stayId).expect(200);
    const first = await stayRow(stay.stayId);
    const again = await checkOut(a, stay.stayId).expect(200);
    expect(again.body).toMatchObject({ cleaningRush: false });
    expect(await stayRow(stay.stayId)).toEqual(first);
  });

  it('gửi lại lệnh trả: còn dọn gấp thì báo lại; đã dọn xong hoặc lượt cũ không có nhắc thì không', async () => {
    const stay = await guestIn(a, '102', ago(180), ago(60));
    await insertStay(a, later(5), later(65), { room: '102' });
    await checkOut(a, stay.stayId).expect(200);
    const again = await checkOut(a, stay.stayId).expect(200);
    expect(again.body).toMatchObject({ cleaningRush: true });
    await cleaned(a, '102', stay.stayId).expect(200);
    const afterCleaned = await checkOut(a, stay.stayId).expect(200);
    expect(afterCleaned.body).toMatchObject({ cleaningRush: false });

    // Lượt trả muộn từ trước migration: không có cờ, không có dòng nhắc.
    const old = await guestIn(a, '202', ago(180), ago(60));
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = now() - interval '5 minutes'
       WHERE id = $1`,
      [old.stayId],
    );
    await pool.query('DELETE FROM room_cleaning WHERE booking_room_id = $1', [
      old.stayId,
    ]);
    const oldAgain = await checkOut(a, old.stayId).expect(200);
    expect(oldAgain.body).toMatchObject({ cleaningRush: false });
  });

  it('dọn 0 phút: trả muộn như trước câu 103 (không giữ thêm, không dọn gấp), vẫn nhắc "Chưa dọn"', async () => {
    await pool.query('UPDATE hotels SET cleaning_minutes = 0 WHERE id = $1', [
      a.id,
    ]);
    const end = ago(60);
    const stay = await guestIn(a, '102', ago(180), end);
    // Lượt kế tiếp đã xếp sát lúc này: dọn 0 phút thì không có phút dọn nào để vướng.
    await insertStay(a, later(1), later(61), { room: '102' });
    const response = await checkOut(a, stay.stayId).expect(200);
    expect(response.body).toMatchObject({
      status: 'checked_out',
      cleaningRush: false,
    });
    const row = await stayRow(stay.stayId);
    expect(row.cleanAfterCheckout).toBe(false);
    expect(Math.abs(minutesBetween(end, row.occupiedUntil))).toBeLessThan(1);
    const view = await roomsView(a);
    expect(view['102'].cleaning).toMatchObject({
      bookingRoomId: stay.stayId,
      rush: false,
    });
    await expectInventoryExact();
    await expectNoOverlap();
  });

  it('cờ phút dọn sau trả chỉ bật được lúc trả phòng, không bật hay tắt sau đó', async () => {
    const stay = await guestIn(a, '102', ago(180), ago(60));
    await checkOut(a, stay.stayId).expect(200);
    await expect(
      pool.query(
        'UPDATE booking_rooms SET clean_after_checkout = false WHERE id = $1',
        [stay.stayId],
      ),
    ).rejects.toMatchObject({
      constraint: 'booking_rooms_clean_after_checkout',
    });
    const other = await guestIn(a, '202', ago(30), later(60));
    await expect(
      pool.query(
        'UPDATE booking_rooms SET clean_after_checkout = true WHERE id = $1',
        [other.stayId],
      ),
    ).rejects.toMatchObject({
      constraint: 'booking_rooms_clean_after_checkout',
    });
  });

  it('không ghi outbox nào ngoài booking.checked_out của trigger', async () => {
    const stay = await guestIn(a, '102', ago(180), ago(60));
    await pool.query('DELETE FROM outbox_events');
    await checkOut(a, stay.stayId).expect(200);
    const { rows } = await pool.query<{ type: string }>(
      'SELECT type FROM outbox_events WHERE booking_id = $1',
      [stay.bookingId],
    );
    expect(rows.map((r) => r.type)).toEqual(['booking.checked_out']);
  });
});

describe('Lượt cũ đã qua giờ mà quầy chưa chốt không làm báo dọn gấp oan', () => {
  const rush = async (room: string) =>
    (await roomsView(a))[room].cleaning?.rush;

  it('chỉ vướng lượt cũ cùng phòng: không báo, kể cả sau khi chốt không đến; không đụng lượt cũ', async () => {
    const stay = await guestIn(a, '102', ago(300), ago(200));
    const dead = await insertStay(a, ago(150), ago(90), { room: '102' });
    const deadBefore = await stayRow(dead.stayId);
    const response = await checkOut(a, stay.stayId).expect(200);
    expect(response.body).toMatchObject({
      status: 'checked_out',
      cleaningRush: false,
    });
    expect(await rush('102')).toBe(false);
    expect(await stayRow(dead.stayId)).toEqual(deadBefore);
    // Chưa sửa: ràng buộc chống trùng vẫn vướng lượt cũ nên không giữ được phút dọn.
    const row = await stayRow(stay.stayId);
    expect(row.cleanAfterCheckout).toBe(false);
    expect(minutesBetween(ago(200), row.occupiedUntil)).toBeCloseTo(
      CLEANING,
      0,
    );
    const { rows } = await pool.query<{ details: object }>(
      `SELECT details FROM audit_log WHERE action = 'booking.checked_out'`,
    );
    expect(rows).toHaveLength(1);
    expect(rows[0].details).toMatchObject({ cleaningRush: false });

    const again = await checkOut(a, stay.stayId).expect(200);
    expect(again.body).toMatchObject({ cleaningRush: false });
    await post(a.tokens.LT, `/booking-rooms/${dead.stayId}/no-show`).expect(
      200,
    );
    expect(await rush('102')).toBe(false);
    await expectInventoryExact();
    await expectNoOverlap();
  });

  it('có lượt cũ và cả khách kế tiếp thật: vẫn báo', async () => {
    const stay = await guestIn(a, '102', ago(300), ago(200));
    await insertStay(a, ago(150), ago(90), { room: '102' });
    await insertStay(a, later(5), later(65), { room: '102' });
    const response = await checkOut(a, stay.stayId).expect(200);
    expect(response.body).toMatchObject({ cleaningRush: true });
    expect(await rush('102')).toBe(true);
    await expectNoOverlap();
  });

  it('khách tới trễ nhưng chưa hết giờ hẹn vẫn tính là khách kế tiếp', async () => {
    const stay = await guestIn(a, '102', ago(300), ago(200));
    await insertStay(a, ago(60), later(20), { room: '102' });
    const response = await checkOut(a, stay.stayId).expect(200);
    expect(response.body).toMatchObject({ cleaningRush: true });
  });

  it('phòng mất phút dọn vì lượt cũ rồi có khách mới xếp vào ngay: khi đó mới báo', async () => {
    const stay = await guestIn(a, '102', ago(300), ago(200));
    await insertStay(a, ago(150), ago(90), { room: '102' });
    await checkOut(a, stay.stayId).expect(200);
    expect(await rush('102')).toBe(false);
    await insertStay(a, later(5), later(65), { room: '102' });
    expect(await rush('102')).toBe(true);
  });

  it('có lượt cũ mà hạng kín thật ở giờ dọn: vẫn báo', async () => {
    const stay = await guestIn(a, '102', ago(300), ago(200));
    await insertStay(a, ago(150), ago(90), { room: '102' });
    await insertStay(a, ago(5), later(90), { room: '202' });
    await insertStay(a, ago(5), later(90));
    const response = await checkOut(a, stay.stayId).expect(200);
    expect(response.body).toMatchObject({ cleaningRush: true });
    await expectInventoryExact();
  });

  it('có lượt cũ, phòng còn lại có khách quá giờ mà có đơn chưa xếp phòng: vẫn báo', async () => {
    const stay = await guestIn(a, '102', ago(300), ago(200));
    await insertStay(a, ago(150), ago(90), { room: '102' });
    await guestIn(a, '202', ago(300), ago(120));
    await insertStay(a, ago(5), later(90));
    const response = await checkOut(a, stay.stayId).expect(200);
    expect(response.body).toMatchObject({ cleaningRush: true });
  });

  it('hạng chỉ kín vì phút dọn của lượt cũ chưa xếp phòng: không báo', async () => {
    const stay = await guestIn(a, '102', ago(180), ago(60));
    // Hết giờ 1 phút trước, phút dọn của lượt này còn chiếm tồn của hạng.
    await insertStay(a, ago(50), ago(1));
    await insertStay(a, ago(5), later(90), { room: '202' });
    const response = await checkOut(a, stay.stayId).expect(200);
    expect((await stayRow(stay.stayId)).cleanAfterCheckout).toBe(false);
    expect(response.body).toMatchObject({ cleaningRush: false });
    await expectInventoryExact();
  });

  it('chốt lượt cũ cùng phòng bằng "Khách đã ở xong": không bật lại báo', async () => {
    const stay = await guestIn(a, '102', ago(300), ago(200));
    // Đơn chồng giờ dọn (60 -> 30 phút trước), đã hết giờ hẹn.
    const dead = await insertStay(a, ago(50), ago(5), { room: '102' });
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
      [stay.stayId, ago(60)],
    );
    expect(await rush('102')).toBe(false);
    await post(a.tokens.QL, `/booking-rooms/${dead.stayId}/stayed`, {
      roomId: a.rooms['102'],
      reason: 'Quay quen bam',
      confirmEndedPeriod: true,
    }).expect(200);
    expect((await stayRow(dead.stayId)).status).toBe('checked_out');
    expect((await roomsView(a))['102'].cleaning).toMatchObject({
      bookingRoomId: stay.stayId,
      rush: false,
    });
    await expectNoOverlap();
  });

  /**
   * 102 trả từ lâu (giờ dọn đã qua), mất phút dọn; 202 có khách đã quá giờ, nhận phòng lúc
   * `guestFrom`; một đơn chưa xếp phòng chồng giờ dọn. Trả về lượt đã trả ở 102.
   */
  async function vacatedLongAgo(guestFrom: number) {
    const stay = await guestIn(a, '102', ago(600), ago(400));
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
      [stay.stayId, ago(300)],
    );
    await guestIn(a, '202', ago(guestFrom), ago(guestFrom - 60));
    await insertStay(a, ago(310), later(60));
    return stay;
  }

  it('khách quá giờ nhận phòng sau khi hết giờ dọn: không tính là hạng kín lúc dọn', async () => {
    // Giờ dọn: 300 -> 270 phút trước. Khách ở 202 vào 180 phút trước, quá giờ từ 120.
    const stay = await vacatedLongAgo(180);
    expect((await roomsView(a))['102'].cleaning).toMatchObject({
      bookingRoomId: stay.stayId,
      rush: false,
    });
  });

  it('khách quá giờ đã ở từ trước giờ dọn: vẫn tính, vẫn báo', async () => {
    // Khách ở 202 vào 500 phút trước, quá giờ từ 440: khoảng chiếm đã ghi hết trước giờ dọn.
    await vacatedLongAgo(500);
    expect(await rush('102')).toBe(true);
  });

  it('khách ở dài ngày (365 ngày) vẫn tính vào hạng kín', async () => {
    const day = 1440;
    await insertStay(a, ago(364 * day), later(day), { room: '202' });
    const stay = await guestIn(a, '102', ago(300), ago(200));
    await insertStay(a, ago(5), later(90));
    const response = await checkOut(a, stay.stayId).expect(200);
    expect(response.body).toMatchObject({ cleaningRush: true });
  });
});

describe('"Chưa dọn" và "Đã dọn xong" (câu 101: A)', () => {
  it('trả phòng thì phòng hiện "Chưa dọn" tới khi bấm, kể cả hết phút dọn', async () => {
    const stay = await guestIn(a, '102', ago(30), later(90));
    await checkOut(a, stay.stayId).expect(200);
    // Như đã qua hết phút dọn.
    await pool.query(
      `UPDATE room_cleaning SET vacated_at = vacated_at - interval '2 hours'`,
    );
    let view = await roomsView(a);
    expect(view['102'].cleaning).toMatchObject({
      bookingRoomId: stay.stayId,
      rush: false,
    });
    expect(view['202'].cleaning).toBeNull();

    const response = await cleaned(a, '102', stay.stayId).expect(200);
    expect(response.body).toMatchObject({
      roomId: a.rooms['102'],
      bookingRoomId: stay.stayId,
      cleanedBy: { id: a.staff.LT },
    });
    view = await roomsView(a);
    expect(view['102'].cleaning).toBeNull();
    const audits = await cleanedAudits(a);
    expect(audits).toHaveLength(1);
    expect(audits[0]).toMatchObject({
      actor_id: a.staff.LT,
      target_id: a.rooms['102'],
      details: { bookingRoomId: stay.stayId },
    });
  });

  it('bấm lại hoặc hai máy cùng bấm: một lần ghi, cả hai đều thành công', async () => {
    const stay = await guestIn(a, '102', ago(30), later(90));
    await checkOut(a, stay.stayId).expect(200);
    const [one, two] = await Promise.all([
      cleaned(a, '102', stay.stayId, a.tokens.LT),
      cleaned(a, '102', stay.stayId, a.tokens.LT2),
    ]);
    expect(one.status).toBe(200);
    expect(two.status).toBe(200);
    expect((one.body as { cleanedAt: string }).cleanedAt).toBe(
      (two.body as { cleanedAt: string }).cleanedAt,
    );
    await cleaned(a, '102', stay.stayId).expect(200);
    expect(await cleanedAudits(a)).toHaveLength(1);
  });

  it('màn hình cũ (lượt trả trước) không xoá "Chưa dọn" của lượt trả sau', async () => {
    const first = await guestIn(a, '102', ago(240), ago(200));
    // Trả từ lâu (ghi thẳng database, trigger vẫn ghi "Chưa dọn").
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
      [first.stayId, ago(200)],
    );
    await cleaned(a, '102', first.stayId).expect(200);
    const second = await guestIn(a, '102', ago(20), later(60));
    await checkOut(a, second.stayId).expect(200);
    await cleaned(a, '102', first.stayId).expect(409);
    expect((await roomsView(a))['102'].cleaning).toMatchObject({
      bookingRoomId: second.stayId,
    });
  });

  it('chưa dọn vẫn nhận khách vào phòng được (chỉ để nhắc)', async () => {
    await pool.query('UPDATE hotels SET cleaning_minutes = 0 WHERE id = $1', [
      a.id,
    ]);
    try {
      const stay = await guestIn(a, '102', ago(30), later(90));
      await checkOut(a, stay.stayId).expect(200);
      const walkIn = await post(a.tokens.LT, '/bookings/walk-in', {
        roomId: a.rooms['102'],
        stayType: 'hour',
        endsAt: later(60).toISOString(),
      });
      expect(walkIn.status).toBe(201);
    } finally {
      await pool.query(
        'UPDATE hotels SET cleaning_minutes = $2 WHERE id = $1',
        [a.id, CLEANING],
      );
    }
  });

  it('chuyển phòng: phòng cũ hiện "Chưa dọn"', async () => {
    const stay = await guestIn(a, '102', ago(30), later(90));
    await post(a.tokens.LT, `/booking-rooms/${stay.stayId}/move`, {
      roomId: a.rooms['202'],
    }).expect(200);
    expect((await roomsView(a))['102'].cleaning).toMatchObject({
      bookingRoomId: stay.stayId,
    });
  });

  it('"Khách đã ở xong" (câu 98) không làm phòng hiện "Chưa dọn"', async () => {
    const stay = await insertStay(a, ago(240), ago(180));
    await post(a.tokens.QL, `/booking-rooms/${stay.stayId}/stayed`, {
      roomId: a.rooms['202'],
      reason: 'Quay quen bam',
      confirmEndedPeriod: true,
    }).expect(200);
    expect((await roomsView(a))['202'].cleaning).toBeNull();
  });

  it('phân quyền: kế toán không bấm được, khách sạn khác không thấy phòng', async () => {
    const stay = await guestIn(a, '102', ago(30), later(90));
    await checkOut(a, stay.stayId).expect(200);
    await cleaned(a, '102', stay.stayId, a.tokens.KT).expect(403);
    await post(b.tokens.LT, `/rooms/${a.rooms['102']}/cleaned`, {
      bookingRoomId: stay.stayId,
    }).expect(404);
    await post(undefined, `/rooms/${a.rooms['102']}/cleaned`, {
      bookingRoomId: stay.stayId,
    }).expect(401);
    await cleaned(a, '202', stay.stayId).expect(409);
    expect((await roomsView(a))['102'].cleaning).not.toBeNull();
    expect(await cleanedAudits(a)).toHaveLength(0);
  });

  it('người vừa bị khoá không bấm được (đọc lại quyền trong transaction)', async () => {
    const stay = await guestIn(a, '102', ago(30), later(90));
    await checkOut(a, stay.stayId).expect(200);
    await pool.query('UPDATE staff SET is_active = false WHERE id = $1', [
      a.staff.LT2,
    ]);
    try {
      const response = await cleaned(a, '102', stay.stayId, a.tokens.LT2);
      expect([401, 403]).toContain(response.status);
      expect((await roomsView(a))['102'].cleaning).not.toBeNull();
    } finally {
      await pool.query('UPDATE staff SET is_active = true WHERE id = $1', [
        a.staff.LT2,
      ]);
    }
  });
});
