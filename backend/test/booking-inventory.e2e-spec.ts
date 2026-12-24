import {
  BadRequestException,
  ConflictException,
  NotFoundException,
} from '@nestjs/common';
import { Test, TestingModule } from '@nestjs/testing';
import pg from 'pg';
import { BookingModule } from '../src/booking/booking.module.js';
import { BookingService } from '../src/booking/booking.service.js';
import { FrontDeskService } from '../src/booking/front-desk.service.js';
import { DatabaseModule } from '../src/database/database.module.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';
import { futureDate } from './support/future-date.js';

const HOTEL = '00000000-0000-4000-8000-00000000000a';
const OTHER_HOTEL = '00000000-0000-4000-8000-00000000000b';
const ACTOR = {
  hotelId: HOTEL,
  staffId: '00000000-0000-4000-8000-0000000000a1',
};
const OTHER_ACTOR = {
  hotelId: OTHER_HOTEL,
  staffId: '00000000-0000-4000-8000-0000000000b1',
};

let database: TestDatabase;
let pool: pg.Pool;
let moduleRef: TestingModule;
let bookings: BookingService;
let standard: string;
let deluxe: string;
let rooms: Record<string, string>;

const DATE = futureDate();
const at = (time: string) => new Date(`${DATE}T${time}:00+07:00`);

const request = (
  from: string,
  to: string,
  roomTypeIds: string[] = [standard],
) => ({
  channelCode: 'direct',
  rooms: roomTypeIds.map((roomTypeId) => ({
    roomTypeId,
    stayType: 'hour' as const,
    startsAt: at(from),
    endsAt: at(to),
  })),
});
const hold = async (from: string, to: string, types?: string[]) =>
  (await bookings.hold(ACTOR, request(from, to, types))).bookingId;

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
    `WITH stays AS (
       SELECT br.id, br.room_id, COALESCE(r.room_type_id, br.room_type_id) AS room_type_id,
         bk.status = 'held' AND br.room_id IS NULL AS is_held, b AS block_start
       FROM booking_rooms br
       JOIN bookings bk ON bk.id = br.booking_id
       LEFT JOIN rooms r ON r.id = br.room_id
       CROSS JOIN LATERAL blocks_of(br.occupied) AS b
       WHERE br.status IN ('reserved', 'checked_in', 'checked_out')
     ), real AS (
       SELECT room_type_id, block_start,
         count(*) FILTER (WHERE is_held)::int AS held,
         -- Mỗi phòng thật chỉ tính một lần trong một block.
         count(DISTINCT COALESCE(room_id, id)) FILTER (WHERE NOT is_held)::int AS booked
       FROM stays GROUP BY 1, 2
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
  await database.clear();
  await pool.query(
    `INSERT INTO hotels (id, name) VALUES ($1, 'A'), ($2, 'B')`,
    [HOTEL, OTHER_HOTEL],
  );
  await pool.query(
    `INSERT INTO staff (id, hotel_id, code, display_name, role, password_hash)
     VALUES ($1, $2, 'LT', 'LT', 'receptionist', 'x'), ($3, $4, 'LT', 'LT', 'receptionist', 'x')`,
    [ACTOR.staffId, HOTEL, OTHER_ACTOR.staffId, OTHER_HOTEL],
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
      ACTOR,
      request('14:00', '16:00'),
    );
    const minutes = (holdExpiresAt.getTime() - Date.now()) / 60_000;
    expect(minutes).toBeGreaterThan(9.5);
    expect(minutes).toBeLessThan(10.5);

    await bookings.confirm(ACTOR, bookingId);
    await bookings.confirm(ACTOR, bookingId);
    const { rows } = await pool.query(
      'SELECT DISTINCT held, booked FROM room_availability',
    );
    expect(rows).toEqual([{ held: 0, booked: 1 }]);
  });

  it('quá hạn thì phòng bán lại được ngay và không xác nhận được nữa', async () => {
    const late = await hold('14:00', '16:00', [deluxe]);
    await overdue(late);
    await expect(bookings.confirm(ACTOR, late)).rejects.toThrow(
      ConflictException,
    );
    await hold('14:00', '16:00', [deluxe]);
    await expect(bookings.confirm(ACTOR, late)).rejects.toThrow(
      ConflictException,
    );
  });

  it('xác nhận và huỷ cùng lúc thì kết thúc ở một trạng thái rõ ràng', async () => {
    const id = await hold('14:00', '16:00');
    await Promise.allSettled([
      bookings.confirm(ACTOR, id),
      bookings.cancel(ACTOR, id),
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
    await expect(bookings.confirm(OTHER_ACTOR, id)).rejects.toThrow(
      NotFoundException,
    );
    await expect(bookings.cancel(OTHER_ACTOR, id)).rejects.toThrow(
      NotFoundException,
    );
  });
});

describe('đơn nhập muộn: giờ vào đã qua, giờ ra còn ở phía trước', () => {
  // Phút tính từ bây giờ.
  it.each([
    ['vào trước 1 phút', -1, 119],
    ['vào từ 10 giờ trước', -600, 240],
  ])('%s: giữ chỗ, xác nhận rồi nhận phòng ngay', async (_, from, to) => {
    const after = (minutes: number) => new Date(Date.now() + minutes * 60_000);
    const { bookingId } = await bookings.hold(ACTOR, {
      channelCode: 'zalo',
      rooms: [
        {
          roomTypeId: standard,
          stayType: 'hour',
          startsAt: after(from),
          endsAt: after(to),
        },
      ],
    });
    await bookings.confirm(ACTOR, bookingId);
    const { rows } = await pool.query<{ id: string }>(
      'SELECT id FROM booking_rooms WHERE booking_id = $1',
      [bookingId],
    );
    const stay = await moduleRef
      .get(FrontDeskService)
      .checkIn(ACTOR, rows[0].id, rooms['102']);
    expect(stay.status).toBe('checked_in');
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
    await bookings.confirm(ACTOR, id);
    await assign(id, '101');
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE booking_id = $1`,
      [id, at('14:00')],
    );
    await expect(bookings.cancel(ACTOR, id)).rejects.toThrow(ConflictException);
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

describe('thao tác tại quầy khi hạng đang đầy', () => {
  /** Thêm booking đã xác nhận và gán sẵn phòng, trả về id lượt ở. */
  async function stay(
    roomCode: string,
    from: string | Date,
    to: string | Date,
  ): Promise<string> {
    const time = (t: string | Date) => (typeof t === 'string' ? at(t) : t);
    const { rows } = await pool.query<{ id: string }>(
      `WITH b AS (
         INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'zalo') RETURNING id
       )
       INSERT INTO booking_rooms
         (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
       SELECT $1, b.id, r.room_type_id, r.id, 'hour', $3, $4 FROM b, rooms r WHERE r.id = $2
       RETURNING id`,
      [HOTEL, rooms[roomCode], time(from), time(to)],
    );
    return rows[0].id;
  }
  const checkIn = (id: string, time: Date) =>
    pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE id = $1`,
      [id, time],
    );
  const checkOut = (id: string, time: Date) =>
    pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
      [id, time],
    );
  const setActive = (code: string, active: boolean) =>
    pool.query('UPDATE rooms SET is_active = $2 WHERE id = $1', [
      rooms[code],
      active,
    ]);
  const minutesFromNow = (n: number) => new Date(Date.now() + n * 60_000);

  it('nhận khách sớm vào phòng vừa trống', async () => {
    await stay('202', '12:00', '16:00');
    const first = await stay('102', '12:00', '14:00');
    const next = await stay('102', '14:00', '16:00');
    await checkIn(first, at('12:00'));
    await checkOut(first, at('13:40'));
    await checkIn(next, at('13:50'));
  });

  it('hai lượt nối nhau giờ lẻ chỉ tính một phòng', async () => {
    await stay('202', '14:00', '20:00');
    await stay('102', '14:00', '16:10');
    const next = await stay('102', '16:15', '18:00');
    expect((await free('16:00', '16:30')).STANDARD).toBe(0);
    // Bỏ một lượt thì phòng vẫn bận trong block chung vì lượt kia.
    await pool.query(
      `UPDATE booking_rooms SET status = 'cancelled' WHERE id = $1`,
      [next],
    );
    expect((await free('16:00', '16:30')).STANDARD).toBe(0);
    expect((await free('16:30', '18:00')).STANDARD).toBe(1);
  });

  it('khách no-show quay lại không vào được phòng đã ngừng', async () => {
    const id = await stay('102', minutesFromNow(-120), minutesFromNow(-60));
    await pool.query(
      `UPDATE booking_rooms SET status = 'no_show' WHERE id = $1`,
      [id],
    );
    await setActive('102', false);
    await expect(checkIn(id, minutesFromNow(-90))).rejects.toMatchObject({
      constraint: 'booking_rooms_room_active',
    });
  });

  it('khách đến muộn nhận được phòng mà khách khác vừa trả', async () => {
    const late = await stay('102', minutesFromNow(-240), minutesFromNow(-10));
    await pool.query(
      `UPDATE booking_rooms SET status = 'no_show' WHERE id = $1`,
      [late],
    );
    const other = await stay('102', minutesFromNow(-300), minutesFromNow(-180));
    await checkIn(other, minutesFromNow(-300));
    await checkOut(other, minutesFromNow(-195));
    await checkIn(late, minutesFromNow(-180));
  });

  it('quá giờ ra thì phải gia hạn mới nhận phòng được', async () => {
    const id = await stay('102', '14:00', '16:00');
    for (const time of ['16:00', '16:30']) {
      await expect(checkIn(id, at(time))).rejects.toMatchObject({
        constraint: 'booking_rooms_check_in_before_end',
      });
    }
    await pool.query('UPDATE booking_rooms SET ends_at = $2 WHERE id = $1', [
      id,
      at('18:00'),
    ]);
    await checkIn(id, at('16:30'));
    expect((await free('16:30', '18:00')).STANDARD).toBe(1);
  });

  it('gõ nhầm ngày nhận phòng thì bị từ chối, không tạo tồn phòng rác', async () => {
    const id = await stay('102', '14:00', '16:00');
    for (const time of ['2007-01-10 14:00+07', '-infinity']) {
      await expect(
        pool.query(
          `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE id = $1`,
          [id, time],
        ),
      ).rejects.toMatchObject({
        constraint: 'booking_rooms_check_in_not_too_early',
      });
    }
    const { rows } = await pool.query(
      'SELECT count(*)::int AS n FROM room_availability',
    );
    expect(rows[0].n).toBe(4);
  });

  it('ngừng được phòng ngay sau khi khách trả, dù hạng đang đầy', async () => {
    await stay('202', minutesFromNow(-60), minutesFromNow(-1));
    const id = await stay('102', minutesFromNow(-60), minutesFromNow(60));
    await checkIn(id, minutesFromNow(-60));
    await checkOut(id, minutesFromNow(0));
    await setActive('102', false);
  });

  it('sửa lượt cũ sau khi phòng đổi hạng không làm dịch số đếm', async () => {
    const id = await stay('101', minutesFromNow(-300), minutesFromNow(-180));
    await checkIn(id, minutesFromNow(-300));
    await checkOut(id, minutesFromNow(-180));
    const counts = () =>
      pool
        .query(
          'SELECT room_type_id, block_start, booked FROM room_availability ORDER BY 1, 2',
        )
        .then((r) => r.rows);
    const before = await counts();
    const retype = () =>
      pool.query('UPDATE rooms SET room_type_id = $2 WHERE id = $1', [
        rooms['101'],
        standard,
      ]);
    // Từ migration doi-hang-phong database chặn đổi hạng phòng đã có lượt. Test này vẫn kiểm
    // trigger tồn phòng chịu được khi ai đó tắt chốt chặn để sửa tay.
    await expect(retype()).rejects.toMatchObject({
      constraint: 'rooms_type_has_stays',
    });
    await pool.query(
      'ALTER TABLE rooms DISABLE TRIGGER rooms_check_type_change',
    );
    try {
      await retype();
    } finally {
      await pool.query(
        'ALTER TABLE rooms ENABLE TRIGGER rooms_check_type_change',
      );
    }
    await pool.query(
      'UPDATE booking_rooms SET price_vnd = 1000 WHERE id = $1',
      [id],
    );
    expect(await counts()).toEqual(before);
    await pool.query('TRUNCATE bookings CASCADE'); // hạng đã đổi: bỏ qua phép đếm chung
    await pool.query('TRUNCATE room_availability');
  });

  it('thêm nhiều phòng cùng hạng đồng thời không deadlock', async () => {
    await Promise.all(
      Array.from({ length: 15 }, (_, i) =>
        pool.query(
          'INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3)',
          [HOTEL, standard, `N${i}`],
        ),
      ),
    );
    expect((await free('14:00', '16:00')).STANDARD).toBe(17);
  });

  it('chuyển khách đang ở sang phòng khác, giữ lại lịch sử phòng cũ', async () => {
    const other = await stay('202', minutesFromNow(-90), minutesFromNow(60));
    await checkIn(other, minutesFromNow(-90));
    await checkOut(other, minutesFromNow(-10));
    const id = await stay('102', minutesFromNow(-60), minutesFromNow(120));
    await checkIn(id, minutesFromNow(-60));

    await expect(
      pool.query('UPDATE booking_rooms SET room_id = $2 WHERE id = $1', [
        id,
        rooms['202'],
      ]),
    ).rejects.toMatchObject({ constraint: 'booking_rooms_fixed_room' });

    const moved = await bookings.moveGuest(ACTOR, id, rooms['202']);
    const { rows } = await pool.query(
      `SELECT room_id, status, moved_from_id FROM booking_rooms WHERE id IN ($1, $2)
       ORDER BY moved_from_id NULLS FIRST`,
      [id, moved.bookingRoomId],
    );
    expect(rows).toEqual([
      { room_id: rooms['102'], status: 'checked_out', moved_from_id: null },
      { room_id: rooms['202'], status: 'checked_in', moved_from_id: id },
    ]);
  });

  /** Thêm phòng xen kẽ hai hạng: số chẵn Standard, số lẻ Deluxe. */
  async function addRooms(prefix: string, count: number): Promise<string[]> {
    const codes = Array.from({ length: count }, (_, i) => `${prefix}${i}`);
    for (const [i, code] of codes.entries()) {
      const { rows } = await pool.query<{ id: string }>(
        `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3) RETURNING id`,
        [HOTEL, i % 2 ? deluxe : standard, code],
      );
      rooms[code] = rows[0].id;
    }
    return codes;
  }
  /** Khách đang ở, còn `left` phút nữa tới giờ ra. */
  async function guestsIn(codes: string[], left: number): Promise<string[]> {
    const ids: string[] = [];
    for (const code of codes) {
      const id = await stay(code, minutesFromNow(-60), minutesFromNow(left));
      await checkIn(id, minutesFromNow(-60));
      ids.push(id);
    }
    return ids;
  }

  // Deadlock làm mỗi vòng mất hàng chục giây và trả lỗi 40P01 thay cho ConflictException.
  it.each([1, 120])(
    '10 khách cùng chuyển vào một phòng (còn %i phút) thì đúng một khách được, không deadlock',
    async (left) => {
      const guests = await guestsIn(await addRooms('G', 10), left);
      const results = await Promise.allSettled(
        guests.map((id) => bookings.moveGuest(ACTOR, id, rooms['102'])),
      );
      const failed = results.filter((r) => r.status === 'rejected');
      expect(failed).toHaveLength(9);
      for (const f of failed)
        expect(f.reason).toBeInstanceOf(ConflictException);
    },
  );

  it('10 khách đổi chéo hạng, mỗi người một phòng trống, thì đều chuyển được', async () => {
    const from = await addRooms('G', 10);
    const to = await addRooms('T', 11);
    const guests = await guestsIn(from, 120);
    // Lệch một phòng: khách Standard sang Deluxe và ngược lại.
    await Promise.all(
      guests.map((id, i) => bookings.moveGuest(ACTOR, id, rooms[to[i + 1]])),
    );
  });

  it('hạng mới chỉ đầy vì chỗ giữ đã hết hạn thì vẫn chuyển được, còn hạn thì chặn', async () => {
    const [id] = await guestsIn(['102'], 120);
    // Deluxe chỉ có phòng 101, chưa gán cho ai nhưng đang bị giữ chỗ.
    const { bookingId } = await bookings.hold(ACTOR, {
      channelCode: 'direct',
      rooms: [
        {
          roomTypeId: deluxe,
          stayType: 'hour',
          startsAt: minutesFromNow(0),
          endsAt: minutesFromNow(120),
        },
      ],
    });
    const holdStatus = async () =>
      (
        await pool.query<{ status: string }>(
          'SELECT status FROM bookings WHERE id = $1',
          [bookingId],
        )
      ).rows[0].status;

    await expect(bookings.moveGuest(ACTOR, id, rooms['101'])).rejects.toThrow(
      ConflictException,
    );
    expect(await holdStatus()).toBe('held');

    await overdue(bookingId);
    const moved = await bookings.moveGuest(ACTOR, id, rooms['101']);
    const { rows } = await pool.query(
      'SELECT room_id, status FROM booking_rooms WHERE id = $1',
      [moved.bookingRoomId],
    );
    expect(rows).toEqual([{ room_id: rooms['101'], status: 'checked_in' }]);
    expect(await holdStatus()).toBe('expired');
  });

  it('khách quá giờ ra thì không chuyển phòng được, giữ nguyên lượt cũ', async () => {
    const [id] = await guestsIn(['102'], -1);
    await expect(bookings.moveGuest(ACTOR, id, rooms['202'])).rejects.toThrow(
      new ConflictException(
        'Khách đã quá giờ ra, hãy gia hạn trước khi chuyển phòng',
      ),
    );
    const { rows } = await pool.query(
      `SELECT room_id, status, checked_out_at FROM booking_rooms
       WHERE id = $1 OR moved_from_id = $1`,
      [id],
    );
    expect(rows).toEqual([
      { room_id: rooms['102'], status: 'checked_in', checked_out_at: null },
    ]);
  });

  it('phòng mới đang có khách thì giữ nguyên khách ở phòng cũ', async () => {
    const id = await stay('102', minutesFromNow(-60), minutesFromNow(60));
    await checkIn(id, minutesFromNow(-60));
    await checkIn(
      await stay('202', minutesFromNow(-60), minutesFromNow(60)),
      minutesFromNow(-60),
    );
    await expect(bookings.moveGuest(ACTOR, id, rooms['202'])).rejects.toThrow(
      ConflictException,
    );
    await expect(
      bookings.moveGuest(OTHER_ACTOR, id, rooms['202']),
    ).rejects.toThrow(NotFoundException);
    const { rows } = await pool.query(
      'SELECT status FROM booking_rooms WHERE id = $1',
      [id],
    );
    expect(rows[0]).toEqual({ status: 'checked_in' });
  });
});

describe('dữ liệu nhập sai', () => {
  it('báo lỗi rõ thay vì lỗi database thô', async () => {
    const bad = BadRequestException;
    await expect(hold('16:00', '14:00')).rejects.toThrow(bad);
    await expect(
      bookings.findAvailability(HOTEL, at('16:00'), at('14:00')),
    ).rejects.toThrow(bad);
    await expect(hold('14:00', '16:00', [OTHER_HOTEL])).rejects.toThrow(bad);
    const typo = request('14:00', '16:00');
    typo.rooms[0].endsAt = new Date('2127-01-10T16:00:00+07:00');
    await expect(bookings.hold(ACTOR, typo)).rejects.toThrow(bad);
  });

  it('không cho số điện thoại vào biệt danh', async () => {
    const withNickname = (guestNickname: string) =>
      bookings.hold(ACTOR, { ...request('14:00', '16:00'), guestNickname });
    for (const phone of [
      '0900 000 000',
      '0900  000  000',
      '0900/000/000',
      '0900_000_000',
      '+84 (90) 000 0000',
      '900000000',
      '0900 goi minh 000 000',
      '０９０００００００００',
      '０９００-０００ 000',
    ]) {
      await expect(withNickname('Khach, ' + phone), phone).rejects.toThrow(
        BadRequestException,
      );
    }
    // Ngày sinh không phải số điện thoại.
    await bookings.cancel(
      ACTOR,
      (await withNickname('Meo 01/01/1998')).bookingId,
    );
    // Chữ số toàn khổ nhưng chưa đủ dài thì vẫn nhận, và lưu nguyên như khách gõ.
    const wide = (await withNickname('Meo １９９８')).bookingId;
    const { rows } = await pool.query(
      'SELECT guest_nickname FROM bookings WHERE id = $1',
      [wide],
    );
    expect(rows).toEqual([{ guest_nickname: 'Meo １９９８' }]);
    await bookings.cancel(ACTOR, wide);
    // Lỗi trả về cũng không được mang theo số vừa gõ.
    const error = await withNickname('Khach 0900 000 000').catch(
      (e: unknown) => e,
    );
    const { cause } = error as Error;
    expect(cause).toBeInstanceOf(pg.DatabaseError);
    expect(JSON.stringify(cause) + (cause as Error).message).not.toContain(
      '0900',
    );
    const id = (
      await bookings.hold(ACTOR, {
        ...request('14:00', '16:00'),
        guestNickname: 'gau.truc1998',
      })
    ).bookingId;
    for (const phone of ['0900000000', '０９００００００００']) {
      await expect(
        pool.query('UPDATE bookings SET guest_nickname = $2 WHERE id = $1', [
          id,
          phone,
        ]),
      ).rejects.toMatchObject({ constraint: 'bookings_nickname_no_phone' });
    }
  });
});
