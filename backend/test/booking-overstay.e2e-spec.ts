import { ConflictException } from '@nestjs/common';
import { Test, TestingModule } from '@nestjs/testing';
import pg from 'pg';
import { BookingModule } from '../src/booking/booking.module.js';
import { BookingService } from '../src/booking/booking.service.js';
import { FrontDeskService } from '../src/booking/front-desk.service.js';
import { DatabaseModule } from '../src/database/database.module.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

// Khách ở quá giờ chưa trả phòng: phòng coi như còn bận tới khi quầy bấm trả phòng,
// giữ trước 30 phút (mặc định OVERSTAY_HOLD_MINUTES) cộng phút dọn, theo block 30 phút.

const HOTEL = '00000000-0000-4000-8000-00000000000c';
const ACTOR = {
  hotelId: HOTEL,
  staffId: '00000000-0000-4000-8000-0000000000c1',
};
const MINUTE = 60_000;
const BLOCK = 30 * MINUTE;

let database: TestDatabase;
let pool: pg.Pool;
let moduleRef: TestingModule;
let bookings: BookingService;
let desk: FrontDeskService;
let standard: string;
let rooms: Record<string, string>;
/** Block 30 phút chứa giờ database lúc bắt đầu test. */
let current: number;

/** Đầu block thứ `n` tính từ block hiện tại. */
const block = (n: number) => new Date(current + n * BLOCK);

async function standardLeft(from: Date, to: Date): Promise<number> {
  const result = await bookings.findAvailability(HOTEL, from, to);
  return result.find((r) => r.roomTypeId === standard)!.available;
}

const holdStandard = (from: Date, to: Date) =>
  bookings.hold(ACTOR, {
    channelCode: 'direct',
    rooms: [
      { roomTypeId: standard, stayType: 'hour', startsAt: from, endsAt: to },
    ],
  });

/**
 * Lượt ở đã nhận phòng, ghi thẳng vào database (giờ ra trong quá khứ thì service không
 * cho tạo). Trả về id lượt ở.
 */
async function checkedIn(
  roomCode: string,
  startsAt: Date,
  endsAt: Date,
): Promise<string> {
  const { rows } = await pool.query<{ id: string }>(
    `WITH b AS (
       INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'zalo') RETURNING id
     )
     INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
     SELECT $1, b.id, r.room_type_id, r.id, 'hour', $3, $4 FROM b, rooms r WHERE r.id = $2
     RETURNING id`,
    [HOTEL, rooms[roomCode], startsAt, endsAt],
  );
  await pool.query(
    `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at WHERE id = $1`,
    [rows[0].id],
  );
  return rows[0].id;
}

/** Khách nhận phòng 3 giờ trước, giờ ra đã qua `minutes` phút, chưa trả phòng. */
const overstay = (roomCode: string, minutes = 10) =>
  checkedIn(
    roomCode,
    new Date(Date.now() - 3 * 60 * MINUTE),
    new Date(Date.now() - minutes * MINUTE),
  );

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  delete process.env.OVERSTAY_HOLD_MINUTES;
  moduleRef = await Test.createTestingModule({
    imports: [DatabaseModule, BookingModule],
  }).compile();
  bookings = moduleRef.get(BookingService);
  desk = moduleRef.get(FrontDeskService);
}, 60_000);

afterAll(async () => {
  await moduleRef?.close();
  await database?.drop();
});

// 2 phòng Standard, 1 phòng Deluxe, phút dọn 0.
beforeEach(async () => {
  await database.clear();
  await pool.query(`INSERT INTO hotels (id, name) VALUES ($1, 'C')`, [HOTEL]);
  await pool.query(
    `INSERT INTO staff (id, hotel_id, code, display_name, role, password_hash)
     VALUES ($1, $2, 'LT', 'LT', 'receptionist', 'x')`,
    [ACTOR.staffId, HOTEL],
  );
  const { rows: types } = await pool.query<{ id: string; code: string }>(
    `INSERT INTO room_types (hotel_id, code, name, sort_order)
     VALUES ($1, 'STANDARD', 'Standard', 1), ($1, 'DELUXE', 'Deluxe', 2) RETURNING id, code`,
    [HOTEL],
  );
  standard = types.find((t) => t.code === 'STANDARD')!.id;
  const deluxe = types.find((t) => t.code === 'DELUXE')!.id;
  const { rows: added } = await pool.query<{ id: string; code: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     VALUES ($1, $2, '102'), ($1, $2, '202'), ($1, $3, '101') RETURNING id, code`,
    [HOTEL, standard, deluxe],
  );
  rooms = Object.fromEntries(added.map((r) => [r.code, r.id]));
  // Lấy giờ của database. Lỡ qua mốc block giữa chừng thì phần bận chỉ dịch về sau,
  // nên block(1) luôn còn bận; không test block(0) vì lý do đó.
  const { rows } = await pool.query<{ ms: string }>(
    `SELECT extract(epoch FROM date_bin('30 minutes', now(), 'epoch'::timestamptz)) * 1000 AS ms`,
  );
  current = Number(rows[0].ms);
});

describe('tra phòng trống', () => {
  it('phòng khách quá giờ coi như còn bận tới hết block kế tiếp', async () => {
    expect(await standardLeft(block(1), block(2))).toBe(2);
    await overstay('102');
    expect(await standardLeft(block(1), block(2))).toBe(1);
    // Xa hơn 30 phút giữ trước thì vẫn bán được.
    expect(await standardLeft(block(3), block(4))).toBe(2);
  });

  it('block đang chạy vẫn tính là bận', async () => {
    for (const code of ['102', '202']) {
      await checkedIn(code, new Date(Date.now() - 60 * MINUTE), block(1));
    }
    // Lỡ qua mốc block giữa chừng thì khoảng này nằm trọn trong quá khứ: vẫn xét mọi block.
    expect(await standardLeft(block(0), block(1))).toBe(0);
  });

  it('quầy bấm trả phòng thì phòng trống lại ngay', async () => {
    const id = await overstay('102');
    expect(await standardLeft(block(1), block(2))).toBe(1);
    await desk.checkOut(ACTOR, id);
    expect(await standardLeft(block(1), block(2))).toBe(2);
  });

  it('khách chưa tới giờ ra thì không bị giữ trước', async () => {
    await checkedIn('102', new Date(Date.now() - 60 * MINUTE), block(1));
    expect(await standardLeft(block(1), block(2))).toBe(2);
  });

  it('tính cả phút dọn của lượt ở', async () => {
    await pool.query('UPDATE hotels SET cleaning_minutes = 45 WHERE id = $1', [
      HOTEL,
    ]);
    // Quá giờ 60 phút: khoảng chiếm cũ (kể cả 45 phút dọn) đã hết trước bây giờ.
    await overstay('102', 60);
    // now + 30 + 45 phút luôn chạm block(2), không tới block(4).
    expect(await standardLeft(block(2), block(3))).toBe(1);
    expect(await standardLeft(block(4), block(5))).toBe(2);
  });

  it('phòng khách quá giờ đã xếp cho khách sau: đếm cả hai, vì khách sau cần phòng khác', async () => {
    await overstay('102');
    const { bookingId } = await holdStandard(block(1), block(2));
    await bookings.confirm(ACTOR, bookingId);
    await pool.query(
      'UPDATE booking_rooms SET room_id = $2 WHERE booking_id = $1',
      [bookingId, rooms['102']],
    );
    expect(await standardLeft(block(1), block(2))).toBe(0);
  });
});

describe('chặn bán vượt', () => {
  it('giữ chỗ: chỉ còn một phòng cho khung kế tiếp', async () => {
    await overstay('102');
    await holdStandard(block(1), block(2));
    await expect(holdStandard(block(1), block(2))).rejects.toBeInstanceOf(
      ConflictException,
    );
    // Khung xa hơn không bị ảnh hưởng.
    await holdStandard(block(3), block(4));
    await holdStandard(block(3), block(4));
  });

  it('nhiều người cùng giữ chỗ thì đúng số phòng còn lại được', async () => {
    await overstay('102');
    const results = await Promise.allSettled(
      Array.from({ length: 10 }, () => holdStandard(block(1), block(3))),
    );
    expect(results.filter((r) => r.status === 'fulfilled')).toHaveLength(1);
    for (const r of results) {
      if (r.status === 'rejected') {
        expect(r.reason).toBeInstanceOf(ConflictException);
      }
    }
  });

  it('khách vào thẳng quầy không lấy mất phòng đã bán cho khách sắp tới', async () => {
    await overstay('102');
    const { bookingId } = await holdStandard(block(1), block(2));
    await bookings.confirm(ACTOR, bookingId);
    await expect(
      desk.walkIn(ACTOR, {
        roomId: rooms['202'],
        stayType: 'hour',
        endsAt: block(2),
      }),
    ).rejects.toBeInstanceOf(ConflictException);
    // Trả phòng xong thì nhận được.
    const { rows } = await pool.query<{ id: string }>(
      `SELECT id FROM booking_rooms WHERE room_id = $1 AND status = 'checked_in'`,
      [rooms['102']],
    );
    await desk.checkOut(ACTOR, rows[0].id);
    await desk.walkIn(ACTOR, {
      roomId: rooms['202'],
      stayType: 'hour',
      endsAt: block(2),
    });
  });

  it('gia hạn khách khác vào block đang thiếu thì bị chặn, khách quá giờ tự gia hạn thì được', async () => {
    const late = await overstay('102');
    const other = await checkedIn(
      '202',
      new Date(Date.now() - 60 * MINUTE),
      block(1),
    );
    await holdStandard(block(1), block(2));
    await expect(desk.extend(ACTOR, other, block(2))).rejects.toBeInstanceOf(
      ConflictException,
    );
    // Phần bận thêm của khách quá giờ thành giờ đã bán, không bị đếm hai lần.
    await desk.extend(ACTOR, late, block(2));
    expect(await standardLeft(block(1), block(2))).toBe(0);
    await expect(
      desk.extend(ACTOR, other, new Date(block(1).getTime() + MINUTE)),
    ).rejects.toBeInstanceOf(ConflictException);
  });

  /**
   * 3 phòng Standard: 102 quá giờ, 202 có khách, 1 chỗ giữ; block đang chạy đã đầy nên
   * chuyển 202 sang 302 bị chặn. Trả về lượt quá giờ, lượt của 202 và phòng 302.
   */
  async function fullWithOverstay(cleaningMinutes: number) {
    await pool.query('UPDATE hotels SET cleaning_minutes = $2 WHERE id = $1', [
      HOTEL,
      cleaningMinutes,
    ]);
    const { rows: added } = await pool.query<{ id: string }>(
      `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, '302') RETURNING id`,
      [HOTEL, standard],
    );
    // Quá giờ 40 phút (cộng phút dọn): khoảng chiếm đã ghi của 102 kết thúc trước block đang
    // chạy ở mọi thời điểm trong block. Quá ít hơn thì có lúc 102 vẫn bận thật ở block này
    // sau khi trả phòng, và lần chuyển cuối bị database chặn đúng luật.
    const late = await overstay('102', 40 + cleaningMinutes);
    const guest = await checkedIn(
      '202',
      new Date(Date.now() - 60 * MINUTE),
      block(2),
    );
    // 3 phòng Standard: 102 quá giờ, 202 có khách, 1 chỗ giữ. Block đang chạy đã đầy.
    await holdStandard(block(0), block(2));
    // Phòng 202 còn tính bận ở block đang chạy, phòng 302 bận từ bây giờ: cần thêm 1 phòng.
    await expect(
      bookings.moveGuest(ACTOR, guest, added[0].id),
    ).rejects.toBeInstanceOf(ConflictException);
    return { late, guest, to: added[0].id };
  }

  it('chuyển phòng cùng hạng khi hạng đầy (tính cả quá giờ) vẫn bị chặn, như database', async () => {
    // Dọn 0 phút (mặc định): trả muộn thì nhả ngay, như trước câu 103.
    const { late, guest, to } = await fullWithOverstay(0);
    await expect(desk.checkOut(ACTOR, late)).resolves.toMatchObject({
      status: 'checked_out',
      cleaningRush: false,
    });
    await bookings.moveGuest(ACTOR, guest, to);
  });

  it('dọn hơn 0 phút: phòng trả muộn giữ phút dọn từ lúc trả, chuyển phòng vẫn bị chặn', async () => {
    const { late, guest, to } = await fullWithOverstay(10);
    // Câu 103: A: 102 trả muộn vẫn được giữ phút dọn từ lúc trả (hạng còn chỗ ở block đang
    // chạy cho chính nó), nên block đang chạy vẫn đầy và chuyển phòng vẫn bị chặn.
    await expect(desk.checkOut(ACTOR, late)).resolves.toMatchObject({
      status: 'checked_out',
      cleaningRush: false,
    });
    await expect(bookings.moveGuest(ACTOR, guest, to)).rejects.toBeInstanceOf(
      ConflictException,
    );
  });

  it('gia hạn vào block mà chính phòng đó đã được đếm thì không báo hết oan', async () => {
    const guest = await checkedIn(
      '202',
      new Date(Date.now() - 60 * MINUTE),
      block(1),
    );
    // Lượt sau của chính phòng 202 bắt đầu giữa block(1).
    await pool.query(
      `WITH b AS (
         INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'zalo') RETURNING id
       )
       INSERT INTO booking_rooms
         (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
       SELECT $1, b.id, r.room_type_id, r.id, 'hour', $3, $4 FROM b, rooms r WHERE r.id = $2`,
      [
        HOTEL,
        rooms['202'],
        new Date(block(1).getTime() + 15 * MINUTE),
        block(2),
      ],
    );
    await holdStandard(block(1), block(2));
    await overstay('102');

    // Block(1) phòng 202 đã tính bận: gia hạn 10 phút không dùng thêm phòng nào.
    await desk.extend(ACTOR, guest, new Date(block(1).getTime() + 10 * MINUTE));
  });

  it('đổi ra khỏi phòng đang dùng chung block khi thiếu phòng thì bị chặn', async () => {
    const { rows: added } = await pool.query<{ id: string }>(
      `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, '302') RETURNING id`,
      [HOTEL, standard],
    );
    const reserved = async (startsAt: Date, endsAt: Date) => {
      const { rows } = await pool.query<{ id: string }>(
        `WITH b AS (
           INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'zalo') RETURNING id
         )
         INSERT INTO booking_rooms
           (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
         SELECT $1, b.id, r.room_type_id, r.id, 'hour', $3, $4 FROM b, rooms r WHERE r.id = $2
         RETURNING id`,
        [HOTEL, rooms['202'], startsAt, endsAt],
      );
      return rows[0].id;
    };
    // Hai lượt nối nhau ở 202 cùng chạm block(1): chỉ tính một phòng bận.
    const first = await reserved(
      block(1),
      new Date(block(1).getTime() + 10 * MINUTE),
    );
    await reserved(new Date(block(1).getTime() + 15 * MINUTE), block(2));
    await holdStandard(block(1), block(2));
    await overstay('102');

    // Tách sang 302 thì block(1) cần thêm một phòng, không còn phòng nào.
    await expect(
      desk.assignRoom(ACTOR, first, added[0].id),
    ).rejects.toBeInstanceOf(ConflictException);
  });

  it('đang thiếu phòng vẫn trả phòng, huỷ được', async () => {
    // Bán đủ 2 phòng trước, rồi khách 102 mới quá giờ: hạng đang thiếu một phòng.
    const { bookingId } = await holdStandard(block(1), block(2));
    const { bookingId: second } = await holdStandard(block(1), block(2));
    const late = await overstay('102');
    expect(await standardLeft(block(1), block(2))).toBe(0);
    await bookings.cancel(ACTOR, bookingId);
    await desk.checkOut(ACTOR, late);
    expect(await standardLeft(block(1), block(2))).toBe(1);
    await bookings.cancel(ACTOR, second);
  });

  it('lượt đã huỷ, không đến hay đã trả phòng thì không giữ trước', async () => {
    const id = await checkedIn(
      '102',
      new Date(Date.now() - 3 * 60 * MINUTE),
      new Date(Date.now() - 10 * MINUTE),
    );
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = now() WHERE id = $1`,
      [id],
    );
    const { rows } = await pool.query<{ id: string }>(
      `WITH b AS (
         INSERT INTO bookings (hotel_id, channel_code) VALUES ($1, 'zalo') RETURNING id
       )
       INSERT INTO booking_rooms
         (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
       SELECT $1, b.id, $2, $3, 'hour', now() - interval '2 hours', now() - interval '10 minutes'
       FROM b RETURNING id`,
      [HOTEL, standard, rooms['202']],
    );
    await pool.query(
      `UPDATE booking_rooms SET status = 'no_show' WHERE id = $1`,
      [rows[0].id],
    );
    expect(await standardLeft(block(1), block(2))).toBe(2);
    await holdStandard(block(1), block(2));
    await holdStandard(block(1), block(2));
  });
});
