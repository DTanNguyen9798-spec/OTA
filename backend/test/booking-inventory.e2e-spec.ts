import { ConflictException, NotFoundException } from '@nestjs/common';
import { Test, TestingModule } from '@nestjs/testing';
import pg from 'pg';
import { BookingModule } from '../src/booking/booking.module.js';
import { BookingService } from '../src/booking/booking.service.js';
import { DatabaseModule } from '../src/database/database.module.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const HOTEL = '00000000-0000-4000-8000-00000000000a';
const OTHER_HOTEL = '00000000-0000-4000-8000-00000000000b';

let database: TestDatabase;
let pool: pg.Pool;
let moduleRef: TestingModule;
let bookings: BookingService;
let standard: string;
let deluxe: string;
let rooms: Record<string, string>;

const at = (time: string) => new Date(`2027-01-10T${time}:00+07:00`);

const request = (
  from: string,
  to: string,
  roomTypeIds: string[] = [standard],
) => ({
  hotelId: HOTEL,
  channelCode: 'direct',
  rooms: roomTypeIds.map((roomTypeId) => ({
    roomTypeId,
    stayType: 'hour' as const,
    startsAt: at(from),
    endsAt: at(to),
  })),
});
const hold = async (from: string, to: string, types?: string[]) =>
  (await bookings.hold(request(from, to, types))).bookingId;

async function free(from: string, to: string): Promise<Record<string, number>> {
  const result = await bookings.findAvailability(HOTEL, at(from), at(to));
  return Object.fromEntries(result.map((r) => [r.code, r.available]));
}

const overdue = (bookingId: string) =>
  pool.query(
    `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
    [bookingId],
  );
const assign = (bookingId: string, roomCode: string) =>
  pool.query('UPDATE booking_rooms SET room_id = $2 WHERE booking_id = $1', [
    bookingId,
    rooms[roomCode],
  ]);

/** Đếm lại từ booking_rooms và so với số đang lưu: không được lệch block nào. */
async function expectCountsMatch() {
  const { rows } = await pool.query(
    `WITH real AS (
       SELECT COALESCE(r.room_type_id, br.room_type_id) AS room_type_id, b AS block_start,
         count(*) FILTER (WHERE bk.status = 'held')::int AS held,
         count(*) FILTER (WHERE bk.status <> 'held')::int AS booked
       FROM booking_rooms br
       JOIN bookings bk ON bk.id = br.booking_id
       LEFT JOIN rooms r ON r.id = br.room_id
       CROSS JOIN LATERAL blocks_of(br.occupied) AS b
       WHERE br.status IN ('reserved', 'checked_in', 'checked_out')
       GROUP BY 1, 2
     )
     SELECT * FROM room_availability a FULL JOIN real USING (room_type_id, block_start)
     WHERE COALESCE(a.held, 0) <> COALESCE(real.held, 0)
        OR COALESCE(a.booked, 0) <> COALESCE(real.booked, 0)`,
  );
  expect(rows).toEqual([]);
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  moduleRef = await Test.createTestingModule({
    imports: [DatabaseModule, BookingModule],
  }).compile();
  bookings = moduleRef.get(BookingService);
}, 60_000);

afterAll(async () => {
  await moduleRef?.close();
  await database?.drop();
});

// 2 phòng Standard, 1 phòng Deluxe.
beforeEach(async () => {
  await pool.query('TRUNCATE hotels CASCADE');
  await pool.query(
    `INSERT INTO hotels (id, name) VALUES ($1, 'A'), ($2, 'B')`,
    [HOTEL, OTHER_HOTEL],
  );
  const { rows: types } = await pool.query<{ id: string; code: string }>(
    `INSERT INTO room_types (hotel_id, code, name, sort_order)
     VALUES ($1, 'STANDARD', 'Standard', 1), ($1, 'DELUXE', 'Deluxe', 2) RETURNING id, code`,
    [HOTEL],
  );
  standard = types.find((t) => t.code === 'STANDARD')!.id;
  deluxe = types.find((t) => t.code === 'DELUXE')!.id;
  const { rows: added } = await pool.query<{ id: string; code: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     VALUES ($1, $2, '102'), ($1, $2, '202'), ($1, $3, '101') RETURNING id, code`,
    [HOTEL, standard, deluxe],
  );
  rooms = Object.fromEntries(added.map((r) => [r.code, r.id]));
});

afterEach(expectCountsMatch);

describe('chống bán vượt số phòng của hạng', () => {
  it('hết phòng thì từ chối, kể cả khi chưa gán số phòng', async () => {
    await hold('14:00', '16:00');
    await hold('15:00', '17:00');
    await expect(hold('15:30', '16:30')).rejects.toThrow(ConflictException);
    expect(await free('15:00', '16:00')).toEqual({ STANDARD: 0, DELUXE: 1 });
    expect(await free('14:00', '15:00')).toEqual({ STANDARD: 1, DELUXE: 1 });
    // Còn trống lúc 14:00 nhưng hết lúc 15:00 thì cả khoảng là hết.
    expect(await free('14:00', '17:00')).toEqual({ STANDARD: 0, DELUXE: 1 });
    await hold('17:00', '18:00');
  });

  it('30 khách cùng lúc giành 2 phòng thì đúng 2 khách được', async () => {
    const results = await Promise.allSettled(
      Array.from({ length: 30 }, () => hold('20:00', '22:00')),
    );
    const failed = results.filter((r) => r.status === 'rejected');
    expect(failed).toHaveLength(28);
    for (const f of failed) expect(f.reason).toBeInstanceOf(ConflictException);
  });

  it('đơn nhiều phòng lệch giờ, chạy đồng thời, không bán vượt và không lỗi deadlock', async () => {
    const slots = [
      ['14:00', '18:00'],
      ['15:00', '16:00'],
      ['13:30', '15:30'],
      ['16:00', '19:00'],
    ];
    const results = await Promise.allSettled(
      Array.from({ length: 40 }, (_, i) => {
        const [from, to] = slots[i % slots.length];
        return hold(
          from,
          to,
          i % 2 ? [standard, deluxe] : [deluxe, standard, standard],
        );
      }),
    );
    for (const r of results) {
      if (r.status === 'rejected')
        expect(r.reason).toBeInstanceOf(ConflictException);
    }
    expect(results.some((r) => r.status === 'fulfilled')).toBe(true);
  });

  it('đơn nhiều phòng mà thiếu một phòng thì không giữ phòng nào', async () => {
    await expect(
      hold('14:00', '16:00', [standard, deluxe, deluxe]),
    ).rejects.toThrow(ConflictException);
    expect(await free('14:00', '16:00')).toEqual({ STANDARD: 2, DELUXE: 1 });
    const { rows } = await pool.query('SELECT 1 FROM bookings');
    expect(rows).toHaveLength(0);
  });

  it('giờ lẻ chiếm trọn block 30 phút', async () => {
    await hold('14:10', '16:05', [deluxe]);
    expect((await free('13:30', '14:00')).DELUXE).toBe(1);
    expect((await free('14:00', '14:10')).DELUXE).toBe(0);
    expect((await free('16:15', '16:30')).DELUXE).toBe(0);
    expect((await free('16:30', '17:00')).DELUXE).toBe(1);
  });

  it('phút dọn phòng được tính cả khi tra lẫn khi giữ', async () => {
    await pool.query('UPDATE hotels SET cleaning_minutes = 30 WHERE id = $1', [
      HOTEL,
    ]);
    await hold('14:00', '16:00', [deluxe]);
    expect((await free('16:00', '17:00')).DELUXE).toBe(0);
    expect((await free('13:00', '14:00')).DELUXE).toBe(0);
    expect((await free('16:30', '17:00')).DELUXE).toBe(1);
  });
});

describe('giữ chỗ 10 phút', () => {
  it('xác nhận chuyển từ giữ sang bán, gọi lại lần hai vẫn được', async () => {
    const { bookingId, holdExpiresAt } = await bookings.hold(
      request('14:00', '16:00'),
    );
    const minutes = (holdExpiresAt.getTime() - Date.now()) / 60_000;
    expect(minutes).toBeGreaterThan(9.5);
    expect(minutes).toBeLessThan(10.5);

    await bookings.confirm(HOTEL, bookingId);
    await bookings.confirm(HOTEL, bookingId);
    const { rows } = await pool.query(
      'SELECT DISTINCT held, booked FROM room_availability',
    );
    expect(rows).toEqual([{ held: 0, booked: 1 }]);
  });

  it('quá hạn thì phòng bán lại được ngay và không xác nhận được nữa', async () => {
    const late = await hold('14:00', '16:00', [deluxe]);
    await overdue(late);
    await expect(bookings.confirm(HOTEL, late)).rejects.toThrow(
      ConflictException,
    );
    await hold('14:00', '16:00', [deluxe]);
    await expect(bookings.confirm(HOTEL, late)).rejects.toThrow(
      ConflictException,
    );
  });

  it('xác nhận và huỷ cùng lúc thì kết thúc ở một trạng thái rõ ràng', async () => {
    const id = await hold('14:00', '16:00');
    await Promise.allSettled([
      bookings.confirm(HOTEL, id),
      bookings.cancel(HOTEL, id),
    ]);
    const { rows } = await pool.query(
      'SELECT status FROM bookings WHERE id = $1',
      [id],
    );
    expect(rows[0]).toEqual({ status: 'cancelled' });
    expect((await free('14:00', '16:00')).STANDARD).toBe(2);
  });

  it('không đụng được booking của khách sạn khác', async () => {
    const id = await hold('14:00', '16:00');
    await expect(bookings.confirm(OTHER_HOTEL, id)).rejects.toThrow(
      NotFoundException,
    );
    await expect(bookings.cancel(OTHER_HOTEL, id)).rejects.toThrow(
      NotFoundException,
    );
  });
});

describe('gán phòng, trả phòng và đổi phòng', () => {
  it('nâng hạng thì trả lại phòng Standard và trừ phòng Deluxe', async () => {
    const id = await hold('14:00', '16:00');
    await assign(id, '101');
    expect(await free('14:00', '16:00')).toEqual({ STANDARD: 2, DELUXE: 0 });
  });

  it('không nâng hạng vào phòng đã hứa cho khách khác', async () => {
    await hold('14:00', '16:00', [deluxe]);
    const id = await hold('14:00', '16:00');
    await expect(assign(id, '101')).rejects.toMatchObject({
      constraint: 'room_availability_capacity',
    });
  });

  it('trả sớm thì nhả các block còn lại', async () => {
    const id = await hold('14:00', '18:00', [deluxe]);
    await bookings.confirm(HOTEL, id);
    await assign(id, '101');
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE booking_id = $1`,
      [id, at('14:00')],
    );
    await expect(bookings.cancel(HOTEL, id)).rejects.toThrow(ConflictException);
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE booking_id = $1`,
      [id, at('15:00')],
    );
    expect((await free('15:00', '18:00')).DELUXE).toBe(1);
    expect((await free('14:00', '15:00')).DELUXE).toBe(0);
  });

  it('gia hạn thì chiếm thêm block, và bị chặn khi hết phòng', async () => {
    const id = await hold('14:00', '16:00', [deluxe]);
    await hold('18:00', '20:00', [deluxe]);
    const extend = (to: string) =>
      pool.query(
        'UPDATE booking_rooms SET ends_at = $2 WHERE booking_id = $1',
        [id, at(to)],
      );
    await extend('18:00');
    expect((await free('16:00', '18:00')).DELUXE).toBe(0);
    await expect(extend('18:30')).rejects.toMatchObject({
      constraint: 'room_availability_capacity',
    });
  });

  it('ngừng một phòng thì bớt số bán; phòng đang có booking thì không ngừng được', async () => {
    const disable = (code: string) =>
      pool.query('UPDATE rooms SET is_active = false WHERE id = $1', [
        rooms[code],
      ]);
    const id = await hold('14:00', '16:00');
    await disable('202');
    expect((await free('14:00', '16:00')).STANDARD).toBe(0);
    expect((await free('18:00', '20:00')).STANDARD).toBe(1);
    // Phòng cuối cùng của hạng: booking chưa gán phòng vẫn cần nó.
    await expect(disable('102')).rejects.toMatchObject({
      constraint: 'room_availability_capacity',
    });
    await expect(assign(id, '202')).rejects.toMatchObject({
      constraint: 'booking_rooms_room_active',
    });
    await assign(id, '102');
    await expect(disable('102')).rejects.toMatchObject({
      constraint: 'rooms_in_use',
    });
  });
});
