import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { runner } from 'node-pg-migrate';
import pg from 'pg';

// Chạy trên PostgreSQL thật, trong một database tạm được tạo rồi xoá sau khi test.
const root = join(import.meta.dirname, '..');
if (!process.env.DATABASE_URL && existsSync(join(root, '.env'))) {
  process.loadEnvFile(join(root, '.env'));
}

const dbName = `ota_test_${process.pid}_${Date.now()}`;
const HOTEL = '00000000-0000-4000-8000-00000000000a';
const OTHER_HOTEL = '00000000-0000-4000-8000-00000000000b';

let admin: pg.Client;
let pool: pg.Pool;
let typeId: string;
let room101: string;
let room102: string;
let otherHotelRoom: string;

const at = (time: string) => `2027-01-10 ${time}+07`;

async function one(sql: string, params: unknown[] = []): Promise<string> {
  const { rows } = await pool.query<{ id: string }>(sql, params);
  return rows[0].id;
}

const newBooking = (status = 'confirmed') =>
  one(
    `INSERT INTO bookings (hotel_id, channel_code, status, hold_expires_at)
     VALUES ($1, 'zalo', $2, now() + interval '10 minutes') RETURNING id`,
    [HOTEL, status],
  );

async function reserve(
  roomId: string | null,
  from: string,
  to: string,
  options: {
    bookingId?: string;
    cleaning?: number;
    db?: pg.Pool | pg.PoolClient;
  } = {},
): Promise<string> {
  const bookingId = options.bookingId ?? (await newBooking());
  const { rows } = await (options.db ?? pool).query<{ id: string }>(
    `INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at, cleaning_minutes)
     VALUES ($1, $2, $3, $4, 'hour', $5, $6, $7) RETURNING id`,
    [
      HOTEL,
      bookingId,
      typeId,
      roomId,
      at(from),
      at(to),
      options.cleaning ?? null,
    ],
  );
  return rows[0].id;
}

const checkIn = (id: string, time: string) =>
  pool.query(
    `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE id = $1`,
    [id, at(time)],
  );
const checkOut = (id: string, time: string) =>
  pool.query(
    `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
    [id, at(time)],
  );
const setStatus = (id: string, status: string) =>
  pool.query(`UPDATE booking_rooms SET status = $2 WHERE id = $1`, [
    id,
    status,
  ]);
const setBooking = (id: string, status: string) =>
  pool.query(`UPDATE bookings SET status = $2 WHERE id = $1`, [id, status]);

const OVERLAP = { code: '23P01', constraint: 'booking_rooms_no_overlap' };

beforeAll(async () => {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error('Thieu DATABASE_URL');
  admin = new pg.Client({ connectionString: url });
  await admin.connect();
  await admin.query(`CREATE DATABASE ${dbName}`);

  const testUrl = new URL(url);
  testUrl.pathname = `/${dbName}`;
  const migrate = (direction: 'up' | 'down') =>
    runner({
      databaseUrl: testUrl.toString(),
      dir: join(root, 'db', 'migrations'),
      migrationsTable: 'pgmigrations',
      direction,
      count: Infinity,
      log: () => {},
    });
  // up -> down -> up: kiểm tra luôn phần Down Migration.
  await migrate('up');
  await migrate('down');
  await migrate('up');
  pool = new pg.Pool({ connectionString: testUrl.toString() });
}, 60_000);

afterAll(async () => {
  await pool?.end();
  await admin?.query(`DROP DATABASE IF EXISTS ${dbName} WITH (FORCE)`);
  await admin?.end();
});

beforeEach(async () => {
  await pool.query('TRUNCATE hotels CASCADE');
  await pool.query(
    `INSERT INTO hotels (id, name) VALUES ($1, 'A'), ($2, 'B')`,
    [HOTEL, OTHER_HOTEL],
  );
  const addType = (hotel: string) =>
    one(
      `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard') RETURNING id`,
      [hotel],
    );
  const addRoom = (hotel: string, type: string, code: string) =>
    one(
      `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3) RETURNING id`,
      [hotel, type, code],
    );
  typeId = await addType(HOTEL);
  room101 = await addRoom(HOTEL, typeId, '101');
  room102 = await addRoom(HOTEL, typeId, '102');
  otherHotelRoom = await addRoom(
    OTHER_HOTEL,
    await addType(OTHER_HOTEL),
    '101',
  );
});

describe('chống trùng phòng', () => {
  it('chặn hai lượt giao giờ trong cùng phòng', async () => {
    await reserve(room101, '14:00', '16:00');
    await expect(reserve(room101, '15:00', '17:00')).rejects.toMatchObject(
      OVERLAP,
    );
    await expect(reserve(room101, '14:30', '15:00')).rejects.toMatchObject(
      OVERLAP,
    );
  });

  it('cho phép lượt nối tiếp và phòng khác cùng giờ', async () => {
    await reserve(room101, '14:00', '16:00');
    await reserve(room101, '16:00', '18:00');
    await reserve(room102, '14:00', '16:00');
  });

  it('20 yêu cầu đồng thời vào một phòng thì chỉ một yêu cầu thành công', async () => {
    const bookings = await Promise.all(
      Array.from({ length: 20 }, () => newBooking()),
    );
    const results = await Promise.allSettled(
      bookings.map((bookingId) =>
        reserve(room101, '20:00', '22:00', { bookingId }),
      ),
    );
    expect(results.filter((r) => r.status === 'fulfilled')).toHaveLength(1);
    const { rows } = await pool.query(
      'SELECT count(*)::int AS n FROM booking_rooms',
    );
    expect(rows[0]).toEqual({ n: 1 });
  });

  it('chặn khi gán phòng sau, hoặc dời giờ, vào chỗ đã có khách', async () => {
    await reserve(room101, '14:00', '16:00');
    const unassigned = await reserve(null, '15:00', '17:00');
    await expect(
      pool.query('UPDATE booking_rooms SET room_id = $2 WHERE id = $1', [
        unassigned,
        room101,
      ]),
    ).rejects.toMatchObject(OVERLAP);

    const later = await reserve(room101, '16:00', '18:00');
    await expect(
      pool.query('UPDATE booking_rooms SET starts_at = $2 WHERE id = $1', [
        later,
        at('15:30'),
      ]),
    ).rejects.toMatchObject(OVERLAP);
  });

  it('tính cả thời gian dọn phòng', async () => {
    await reserve(room101, '14:00', '16:00', { cleaning: 30 });
    await expect(reserve(room101, '16:15', '18:00')).rejects.toMatchObject(
      OVERLAP,
    );
    await reserve(room101, '16:30', '18:00');
  });

  it('lấy thời gian dọn theo cấu hình khách sạn khi không truyền', async () => {
    await pool.query('UPDATE hotels SET cleaning_minutes = 20 WHERE id = $1', [
      HOTEL,
    ]);
    await reserve(room101, '14:00', '16:00');
    await expect(reserve(room101, '16:10', '18:00')).rejects.toMatchObject(
      OVERLAP,
    );
  });

  it('huỷ hoặc no-show thì nhả phòng', async () => {
    await setStatus(await reserve(room101, '14:00', '16:00'), 'cancelled');
    await setStatus(await reserve(room101, '14:00', '16:00'), 'no_show');
    await reserve(room101, '14:00', '16:00');
  });

  it('không cho khách no-show quay lại khi phòng đã bán cho người khác', async () => {
    const late = await reserve(room101, '14:00', '16:00');
    await setStatus(late, 'no_show');
    await reserve(room101, '14:00', '16:00');
    await expect(checkIn(late, '15:00')).rejects.toMatchObject(OVERLAP);
  });
});

describe('nhận và trả phòng', () => {
  it('trả sớm thì bán lại được phần giờ còn dư', async () => {
    const id = await reserve(room101, '14:00', '18:00');
    await checkIn(id, '14:05');
    await checkOut(id, '15:00');
    await reserve(room101, '15:00', '17:00');
  });

  it('ở quá giờ: khách sau chưa vào được, và vẫn ghi nhận được trả phòng muộn', async () => {
    const first = await reserve(room101, '14:00', '16:00');
    const next = await reserve(room101, '16:00', '18:00');
    await checkIn(first, '14:00');
    await expect(checkIn(next, '16:05')).rejects.toMatchObject({
      code: '23505',
      constraint: 'booking_rooms_one_guest_in_room',
    });
    await checkOut(first, '16:20');
    await checkIn(next, '16:25');
  });

  it('chặn nhận phòng sớm khi đè lên khách trước', async () => {
    await reserve(room101, '14:00', '16:00');
    const next = await reserve(room101, '16:00', '18:00');
    await expect(checkIn(next, '15:30')).rejects.toMatchObject(OVERLAP);
  });

  it('không cho nhảy cóc trạng thái', async () => {
    const transition = { constraint: 'booking_rooms_status_transition' };
    const id = await reserve(room101, '14:00', '16:00');
    await expect(checkOut(id, '16:00')).rejects.toMatchObject(transition);
    await checkIn(id, '14:00');
    await expect(setStatus(id, 'cancelled')).rejects.toMatchObject(transition);
    await checkOut(id, '16:00');
    await expect(setStatus(id, 'reserved')).rejects.toMatchObject(transition);
  });

  it('không nhận phòng khi chưa gán phòng hoặc booking mới chỉ giữ chỗ', async () => {
    await expect(
      checkIn(await reserve(null, '14:00', '16:00'), '14:00'),
    ).rejects.toMatchObject({
      constraint: 'booking_rooms_stay_fields',
    });
    const held = await reserve(room101, '14:00', '16:00', {
      bookingId: await newBooking('held'),
    });
    await expect(checkIn(held, '14:00')).rejects.toMatchObject({
      constraint: 'booking_rooms_booking_active',
    });
  });
});

describe('booking', () => {
  it('huỷ booking nhiều phòng thì nhả tất cả, và không thêm phòng được nữa', async () => {
    const bookingId = await newBooking();
    await reserve(room101, '14:00', '16:00', { bookingId });
    await reserve(room102, '14:00', '16:00', { bookingId });
    await setBooking(bookingId, 'cancelled');
    await reserve(room101, '14:00', '16:00');
    await reserve(room102, '14:00', '16:00');
    await expect(
      reserve(null, '14:00', '16:00', { bookingId }),
    ).rejects.toMatchObject({
      constraint: 'booking_rooms_booking_active',
    });
  });

  it('không huỷ được booking khi khách đã nhận phòng', async () => {
    const bookingId = await newBooking();
    await checkIn(
      await reserve(room101, '14:00', '16:00', { bookingId }),
      '14:00',
    );
    await expect(setBooking(bookingId, 'cancelled')).rejects.toMatchObject({
      constraint: 'bookings_cancel_after_check_in',
    });
  });

  it('không hồi sinh booking đã hết hạn giữ chỗ', async () => {
    const bookingId = await newBooking('held');
    await setBooking(bookingId, 'expired');
    await expect(setBooking(bookingId, 'confirmed')).rejects.toMatchObject({
      constraint: 'bookings_status_transition',
    });
  });

  it('thêm phòng đúng lúc booking đang bị huỷ thì bị chặn', async () => {
    const bookingId = await newBooking();
    const id = await reserve(null, '14:00', '16:00', { bookingId });
    const cancelling = await pool.connect();
    try {
      await cancelling.query('BEGIN');
      await cancelling.query(
        'SELECT 1 FROM bookings WHERE id = $1 FOR UPDATE',
        [bookingId],
      );
      const adding = reserve(room101, '14:00', '16:00', { bookingId }).then(
        () => 'ok',
        (error: pg.DatabaseError) => error.constraint,
      );
      await cancelling.query(
        `UPDATE bookings SET status = 'cancelled' WHERE id = $1`,
        [bookingId],
      );
      await cancelling.query('COMMIT');
      expect(await adding).toBe('booking_rooms_booking_active');
    } finally {
      cancelling.release();
    }
    const { rows } = await pool.query(
      'SELECT status FROM booking_rooms WHERE id = $1',
      [id],
    );
    expect(rows[0]).toEqual({ status: 'cancelled' });
  });

  it('mã đơn của cùng một kênh không tạo được hai lần', async () => {
    const add = (channel: string) =>
      pool.query(
        `INSERT INTO bookings (hotel_id, channel_code, external_code) VALUES ($1, $2, '123')`,
        [HOTEL, channel],
      );
    await add('g2j');
    await add('ez_trip');
    await expect(add('g2j')).rejects.toMatchObject({ code: '23505' });
  });

  it('không gán được phòng của khách sạn khác', async () => {
    await expect(
      reserve(otherHotelRoom, '14:00', '16:00'),
    ).rejects.toMatchObject({
      code: '23503',
    });
  });
});
