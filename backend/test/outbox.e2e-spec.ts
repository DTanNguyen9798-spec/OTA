import { Logger } from '@nestjs/common';
import { Test, TestingModule } from '@nestjs/testing';
import pg from 'pg';
import { BookingModule } from '../src/booking/booking.module.js';
import { BookingService } from '../src/booking/booking.service.js';
import { DatabaseModule } from '../src/database/database.module.js';
import { OutboxModule } from '../src/outbox/outbox.module.js';
import { OutboxEvent, OutboxWorker } from '../src/outbox/outbox.worker.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const HOTEL = '00000000-0000-4000-8000-00000000000a';
const ACTOR = {
  hotelId: HOTEL,
  staffId: '00000000-0000-4000-8000-0000000000a1',
};

let database: TestDatabase;
let pool: pg.Pool;
let moduleRef: TestingModule;
let bookings: BookingService;
let worker: OutboxWorker;
let standard: string;

const build = () =>
  Test.createTestingModule({
    imports: [DatabaseModule, BookingModule, OutboxModule],
  }).compile();

const hold = async () =>
  (
    await bookings.hold(ACTOR, {
      channelCode: 'direct',
      guestNickname: 'Mây',
      rooms: [
        {
          roomTypeId: standard,
          stayType: 'hour',
          startsAt: new Date('2027-01-10T14:00:00+07:00'),
          endsAt: new Date('2027-01-10T16:00:00+07:00'),
        },
      ],
    })
  ).bookingId;

async function pending(): Promise<string[]> {
  const { rows } = await pool.query<{ type: string }>(
    'SELECT type FROM outbox_events ORDER BY id',
  );
  return rows.map((r) => r.type);
}
/** Số giây còn lại tới lúc sự kiện được nhận lại, tính theo đồng hồ PostgreSQL. */
const secondsUntilDue = async () => {
  const { rows } = await pool.query<{ seconds: number }>(
    `SELECT extract(epoch FROM available_at - clock_timestamp())::float8 AS seconds
     FROM outbox_events`,
  );
  expect(rows).toHaveLength(1);
  return rows[0].seconds;
};
const makeDue = () =>
  pool.query('UPDATE outbox_events SET available_at = now()');

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  moduleRef = await build();
  bookings = moduleRef.get(BookingService);
  worker = moduleRef.get(OutboxWorker);
}, 60_000);

afterAll(async () => {
  await moduleRef?.close();
  await database?.drop();
});

// 3 phòng Standard.
beforeEach(async () => {
  await database.clear();
  await pool.query(`INSERT INTO hotels (id, name) VALUES ($1, 'A')`, [HOTEL]);
  await pool.query(
    `INSERT INTO staff (id, hotel_id, code, display_name, role, password_hash)
     VALUES ($1, $2, 'LT', 'LT', 'receptionist', 'x')`,
    [ACTOR.staffId, HOTEL],
  );
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard') RETURNING id`,
    [HOTEL],
  );
  standard = rows[0].id;
  await pool.query(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     VALUES ($1, $2, '102'), ($1, $2, '202'), ($1, $2, '302')`,
    [HOTEL, standard],
  );
});

afterEach(() => vi.restoreAllMocks());

describe('ghi sự kiện cùng transaction với booking', () => {
  it('mỗi lần đổi trạng thái có đúng một sự kiện, gọi lặp không thêm', async () => {
    const id = await hold();
    await bookings.confirm(ACTOR, id);
    await bookings.confirm(ACTOR, id);
    await bookings.cancel(ACTOR, id);
    await bookings.cancel(ACTOR, id);
    expect(await pending()).toEqual([
      'booking.held',
      'booking.confirmed',
      'booking.cancelled',
    ]);
  });

  it('ghi lại đúng trạng thái cũ thì không sinh sự kiện', async () => {
    const id = await hold();
    const { rowCount } = await pool.query(
      'UPDATE bookings SET status = status WHERE id = $1',
      [id],
    );
    expect(rowCount).toBe(1);
    expect(await pending()).toEqual(['booking.held']);
  });

  it('giữ chỗ quá hạn cũng có sự kiện', async () => {
    const id = await hold();
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [id],
    );
    await bookings.releaseExpiredHolds(HOTEL);
    expect(await pending()).toEqual(['booking.held', 'booking.expired']);
  });

  it('giữ chỗ thất bại vì hết phòng thì không để lại sự kiện', async () => {
    await Promise.all([hold(), hold(), hold()]);
    await expect(hold()).rejects.toThrow('Hạng phòng đã hết');
    expect(await pending()).toHaveLength(3);
  });

  it('nhận, trả, chuyển phòng có sự kiện; đổi khác thì không', async () => {
    const id = await hold();
    await bookings.confirm(ACTOR, id);
    await pool.query('DELETE FROM outbox_events');
    const rooms = await pool.query<{ id: string }>(
      `SELECT id FROM rooms WHERE hotel_id = $1 ORDER BY code`,
      [HOTEL],
    );
    // Xếp phòng chỉ đổi room_id: không báo.
    await pool.query(`UPDATE booking_rooms SET room_id = $2 WHERE booking_id = $1`, [
      id,
      rooms.rows[0].id,
    ]);
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at
       WHERE booking_id = $1`,
      [id],
    );
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = checked_in_at + interval '1 hour'
       WHERE booking_id = $1`,
      [id],
    );
    await pool.query(
      `INSERT INTO booking_rooms (hotel_id, booking_id, room_type_id, room_id, moved_from_id,
         stay_type, status, starts_at, ends_at, checked_in_at, cleaning_minutes)
       SELECT hotel_id, booking_id, room_type_id, $2, id, stay_type, 'checked_in',
         checked_out_at, ends_at, checked_out_at, cleaning_minutes
       FROM booking_rooms WHERE booking_id = $1`,
      [id, rooms.rows[1].id],
    );
    expect(await pending()).toEqual([
      'booking.checked_in',
      'booking.checked_out',
      'booking.room_moved',
    ]);
  });
});

describe('đẩy sự kiện', () => {
  it('handler chỉ nhận ID, không có biệt danh; gửi xong thì xoá', async () => {
    const id = await hold();
    const received: OutboxEvent[] = [];
    await worker.deliverBatch(async (event) => void received.push(event));
    expect(received).toEqual([
      {
        id: expect.any(String),
        type: 'booking.held',
        hotelId: HOTEL,
        bookingId: id,
        createdAt: expect.any(Date),
      },
    ]);
    expect(await pending()).toEqual([]);
  });

  it('gửi lỗi thì giữ lại, sự kiện sau của cùng booking không vượt lên trước', async () => {
    const warn = vi
      .spyOn(Logger.prototype, 'warn')
      .mockImplementation(() => {});
    const id = await hold();
    await bookings.confirm(ACTOR, id);
    const other = await hold();

    const received: string[] = [];
    const claimed = await worker.deliverBatch(async (event) => {
      if (event.bookingId === id) throw new Error('khach 0901234567');
      received.push(event.bookingId);
    });
    // Mỗi booking một sự kiện: 'confirmed' phải chờ 'held' gửi xong.
    expect(claimed).toBe(2);
    // Booking khác không bị kẹt theo; log không lộ nội dung lỗi.
    expect(received).toEqual([other]);
    expect(await pending()).toEqual(['booking.held', 'booking.confirmed']);
    expect(String(warn.mock.calls)).not.toContain('0901234567');

    // Chưa tới giờ thử lại thì không ai nhận.
    expect(await worker.deliverBatch(async () => {})).toBe(0);

    await makeDue();
    const order: string[] = [];
    const record = async (event: OutboxEvent) => void order.push(event.type);
    expect(await worker.deliverBatch(record)).toBe(1);
    expect(await worker.deliverBatch(record)).toBe(1);
    expect(order).toEqual(['booking.held', 'booking.confirmed']);
  });

  it('nhiều worker chạy cùng lúc, mỗi sự kiện chỉ gửi một lần', async () => {
    await pool.query(
      `INSERT INTO bookings (hotel_id, channel_code) SELECT $1, 'direct' FROM generate_series(1, 200)`,
      [HOTEL],
    );
    const received: string[] = [];
    const drain = async () => {
      while (
        (await worker.deliverBatch(async (e) => void received.push(e.id))) > 0
      );
    };
    await Promise.all([drain(), drain(), drain(), drain()]);
    await drain();
    expect(received).toHaveLength(200);
    expect(new Set(received).size).toBe(200);
    expect(await pending()).toEqual([]);
  });

  it('handler ném lỗi đồng bộ hoặc treo thì vẫn được gửi lại', async () => {
    vi.spyOn(Logger.prototype, 'warn').mockImplementation(() => {});
    // Rút hạn chờ 5 giây xuống 50 ms cho test.
    const timeout = AbortSignal.timeout.bind(AbortSignal);
    vi.spyOn(AbortSignal, 'timeout').mockImplementation(() => timeout(50));
    await hold();
    await worker.deliverBatch(() => {
      throw new Error('dong bo');
    });
    // Chờ qua hạn: promise hết giờ không có ai bắt thì Vitest báo lỗi ở đây.
    await new Promise((resolve) => setTimeout(resolve, 100));
    await makeDue();
    await worker.deliverBatch(() => new Promise<void>(() => {}));
    const { rows } = await pool.query('SELECT attempts FROM outbox_events');
    expect(rows).toEqual([{ attempts: 2 }]);
  });

  it('worker chậm quá hạn giữ thì không xoá việc worker khác đã nhận lại', async () => {
    await hold();
    await worker.deliverBatch(async () => {
      await makeDue();
      await pool.query('UPDATE outbox_events SET attempts = attempts + 1');
    });
    expect(await pending()).toEqual(['booking.held']);
  });

  it('worker chết giữa chừng thì việc được nhận lại sau khoảng 30 giây', async () => {
    await hold();
    let lease = 0;
    await worker.deliverBatch(async () => {
      lease = await secondsUntilDue();
    });
    // Dài hơn hạn gửi 5 giây để không gửi trùng, đủ ngắn để lễ tân không mất đơn.
    expect(lease).toBeGreaterThan(10);
    expect(lease).toBeLessThanOrEqual(30);
  });

  it('gửi lỗi thì thử lại sau 2, 4 rồi 5 giây, lỗi bao nhiêu lần cũng không chờ lâu hơn', async () => {
    vi.spyOn(Logger.prototype, 'warn').mockImplementation(() => {});
    await hold();
    const delays: number[] = [];
    for (let i = 0; i < 8; i++) {
      await worker.deliverBatch(async () => {
        throw new Error('dich vu ngoai loi');
      });
      delays.push(await secondsUntilDue());
      await makeDue();
    }
    for (const [i, expected] of [2, 4, 5, 5, 5, 5, 5, 5].entries()) {
      expect(delays[i]).toBeLessThanOrEqual(expected);
      expect(delays[i]).toBeGreaterThan(expected - 0.9);
    }
  });

  it('worker chậm báo lỗi trễ thì không dời giờ của việc worker khác đã nhận lại', async () => {
    vi.spyOn(Logger.prototype, 'warn').mockImplementation(() => {});
    await hold();
    await worker.deliverBatch(async () => {
      await pool.query(
        `UPDATE outbox_events
         SET attempts = attempts + 1, available_at = now() + interval '30 seconds'`,
      );
      throw new Error('loi tre');
    });
    // Bị dời về 2 giây thì worker thứ ba sẽ gửi trùng trong lúc worker kia còn đang gửi.
    expect(await secondsUntilDue()).toBeGreaterThan(20);
  });

  it('một lần gửi bị treo không chặn đơn mới', async () => {
    vi.spyOn(Logger.prototype, 'warn').mockImplementation(() => {});
    const stuck = await hold();
    const app = await build();
    const received: string[] = [];
    let stuckStarted = false;
    app.get(OutboxWorker).start((event, signal) => {
      if (event.bookingId !== stuck) {
        received.push(event.bookingId);
        return Promise.resolve();
      }
      stuckStarted = true;
      return new Promise((_, reject) => {
        signal.addEventListener('abort', () => reject(new Error('treo')));
      });
    });
    await vi.waitFor(() => expect(stuckStarted).toBe(true), 3_000);
    const next = await hold();
    // Ngắn hơn hạn chờ 5 giây của lần gửi đang treo.
    await vi.waitFor(() => expect(received).toEqual([next]), 2_500);
    await app.close();
  }, 15_000);

  it('start() tự gửi sự kiện mới, đóng app thì chờ gửi xong rồi dừng', async () => {
    const app = await build();
    const received: string[] = [];
    app.get(OutboxWorker).start(async (event) => {
      await new Promise((resolve) => setTimeout(resolve, 100));
      received.push(event.type);
    });
    await hold();
    await vi.waitFor(
      async () => {
        const { rows } = await pool.query(
          'SELECT 1 FROM outbox_events WHERE attempts > 0',
        );
        expect(rows).toHaveLength(1);
      },
      { timeout: 5_000, interval: 10 },
    );
    await app.close();
    expect(received).toEqual(['booking.held']);
    expect(await pending()).toEqual([]);
  });
});
