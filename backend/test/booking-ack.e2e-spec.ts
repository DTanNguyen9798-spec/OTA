import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AuditService } from '../src/audit/audit.service.js';
import type { Acknowledgement } from '../src/booking/booking-ack.service.js';
import type { BookingView } from '../src/booking/booking-list.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const NICKNAME = 'Gau Truc';
const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';
const ROUNDS = 20;

interface Hotel {
  id: string;
  staff: Record<string, string>;
  tokens: Record<string, string>;
  standard: string;
  rooms: string[];
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let a: Hotel;
let b: Hotel;

const inMinutes = (minutes: number) =>
  new Date(Date.now() + minutes * 60_000).toISOString();
const post = (token: string, path: string, body?: object) => {
  const call = request(app.getHttpServer())
    .post(path)
    .set('Authorization', `Bearer ${token}`);
  return body ? call.send(body) : call;
};
const get = (token: string, path: string, query: object = {}) =>
  request(app.getHttpServer())
    .get(path)
    .query(query)
    .set('Authorization', `Bearer ${token}`);
const acknowledge = (token: string, id: string) =>
  post(token, `/bookings/${id}/acknowledge`);
const cancel = (token: string, id: string) =>
  post(token, `/bookings/${id}/cancel`);

/** Đơn do khách tự đặt. Chưa có API cho khách nên tạo thẳng trong database. */
async function guestOrder(
  hotel: Hotel,
  status: 'held' | 'confirmed' = 'confirmed',
) {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings
       (hotel_id, channel_code, guest_nickname, status, hold_expires_at, needs_ack)
     VALUES ($1, 'direct', $2, $3,
       CASE WHEN $3 = 'held' THEN now() + interval '10 minutes' END, true)
     RETURNING id`,
    [hotel.id, NICKNAME, status],
  );
  const bookingId = rows[0].id;
  const { rows: stays } = await pool.query<{ id: string }>(
    `INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
     VALUES ($1, $2, $3, 'hour', $4, $5) RETURNING id`,
    [hotel.id, bookingId, hotel.standard, inMinutes(-5), inMinutes(115)],
  );
  return { bookingId, stayId: stays[0].id };
}

async function staffOrder(hotel: Hotel) {
  const response = await post(hotel.tokens.LT, '/bookings', {
    channelCode: 'direct',
    rooms: [
      {
        roomTypeId: hotel.standard,
        stayType: 'hour',
        startsAt: inMinutes(-5),
        endsAt: inMinutes(115),
      },
    ],
  }).expect(201);
  const { bookingId } = response.body as { bookingId: string };
  await post(hotel.tokens.LT, `/bookings/${bookingId}/confirm`).expect(200);
  return bookingId;
}

const view = async (hotel: Hotel, id: string) =>
  (await get(hotel.tokens.LT, `/bookings/${id}`).expect(200))
    .body as BookingView;
const waiting = async (hotel: Hotel) =>
  (
    (await get(hotel.tokens.LT, '/bookings', { awaitingAck: true }).expect(200))
      .body as BookingView[]
  ).map((booking) => booking.bookingId);

async function ackLog(bookingId: string) {
  const { rows } = await pool.query<{
    actor_id: string;
    details: Record<string, unknown>;
  }>(
    `SELECT actor_id, details FROM audit_log
     WHERE action = 'booking.acknowledged' AND target_id = $1`,
    [bookingId],
  );
  return rows;
}
/** Sự kiện của đơn. Bỏ sự kiện lượt ở (nhận, trả, chuyển phòng): đã thử ở outbox.e2e-spec. */
async function events(bookingId: string) {
  const { rows } = await pool.query<{ type: string }>(
    `SELECT type FROM outbox_events WHERE booking_id = $1
       AND type NOT IN ('booking.checked_in', 'booking.checked_out', 'booking.room_moved')
     ORDER BY id`,
    [bookingId],
  );
  return rows.map((row) => row.type.replace('booking.', ''));
}

async function addHotel(code: string, passwordHash: string): Promise<Hotel> {
  const { rows } = await pool.query<{ id: string }>(
    'INSERT INTO hotels (name, code) VALUES ($1, $1) RETURNING id',
    [code],
  );
  const id = rows[0].id;
  const staff = await pool.query<{ id: string; code: string }>(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     SELECT $1, c, 'Ten ' || c, r, $2, false FROM (VALUES
       ('CHU', 'owner'), ('QL', 'manager'), ('LT', 'receptionist'), ('KT', 'accountant')
     ) AS t (c, r) RETURNING id, code`,
    [id, passwordHash],
  );
  const types = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name)
     VALUES ($1, 'STANDARD', 'Standard') RETURNING id`,
    [id],
  );
  const standard = types.rows[0].id;
  const rooms = await pool.query<{ id: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     SELECT $1, $2, n::text FROM generate_series(1, 5) AS n RETURNING id`,
    [id, standard],
  );
  const tokens: Record<string, string> = {};
  for (const staffCode of ['CHU', 'QL', 'LT', 'KT']) {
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
    standard,
    rooms: rooms.rows.map((r) => r.id),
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
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();
  const passwordHash = await hasher.hash(PASSWORD);
  a = await addHotel('KSA', passwordHash);
  b = await addHotel('KSB', passwordHash);
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  await pool.query(`
    ALTER TABLE audit_log DISABLE TRIGGER audit_log_append_only;
    TRUNCATE bookings, room_availability, room_block_usage, audit_log CASCADE;
    ALTER TABLE audit_log ENABLE TRIGGER audit_log_append_only;`);
});

afterEach(() => vi.restoreAllMocks());

describe('đơn nào chờ nhận', () => {
  it('đơn khách đặt: chờ từ lúc xác nhận, hẹn báo lại sau đúng 60 giây', async () => {
    const { bookingId } = await guestOrder(a, 'held');
    expect((await view(a, bookingId)).ack).toBeNull();
    expect(await waiting(a)).toEqual([]);
    await acknowledge(a.tokens.LT, bookingId).expect(409);

    // Đơn giữ chỗ từ lâu thì 60 giây vẫn tính từ lúc xác nhận.
    await pool.query(
      `UPDATE bookings SET created_at = now() - interval '5 minutes' WHERE id = $1`,
      [bookingId],
    );
    const before = Date.now();
    await post(a.tokens.LT, `/bookings/${bookingId}/confirm`).expect(200);
    const { rows } = await pool.query<{ seconds: number; since: Date }>(
      `SELECT extract(epoch FROM escalate_at - waiting_since)::int AS seconds,
         waiting_since AS since FROM booking_acks WHERE booking_id = $1`,
      [bookingId],
    );
    expect(rows[0].seconds).toBe(60);
    // Nới 2 giây vì đồng hồ container có thể lệch máy chạy test.
    expect(rows[0].since.getTime()).toBeGreaterThan(before - 2000);
    expect((await view(a, bookingId)).ack).toEqual({
      status: 'waiting',
      waitingSince: rows[0].since.toISOString(),
      acknowledgedAt: null,
      acknowledgedBy: null,
    });
    expect(await waiting(a)).toEqual([bookingId]);
  });

  it('đơn nhân viên tự nhập và khách tại quầy thì không chờ nhận', async () => {
    const bookingId = await staffOrder(a);
    await post(a.tokens.LT, '/bookings/walk-in', {
      roomId: a.rooms[0],
      stayType: 'hour',
      endsAt: inMinutes(60),
    }).expect(201);
    expect(await waiting(a)).toEqual([]);
    expect((await view(a, bookingId)).ack).toBeNull();
    const { body } = await acknowledge(a.tokens.LT, bookingId).expect(409);
    expect(body).toMatchObject({ message: 'Đơn này không cần bấm nhận' });
    expect((await pool.query('SELECT 1 FROM booking_acks')).rowCount).toBe(0);
  });

  it.each(['needsAck', 'needs_ack'])(
    'nhân viên gửi %s thì bị từ chối',
    async (field) => {
      const rooms = [
        {
          roomTypeId: a.standard,
          stayType: 'hour',
          startsAt: inMinutes(10),
          endsAt: inMinutes(70),
        },
      ];
      await post(a.tokens.LT, '/bookings', {
        channelCode: 'direct',
        rooms,
        [field]: true,
      }).expect(400);
      await post(a.tokens.LT, '/bookings/walk-in', {
        roomId: a.rooms[0],
        stayType: 'hour',
        endsAt: inMinutes(60),
        [field]: true,
      }).expect(400);
      expect((await pool.query('SELECT 1 FROM bookings')).rowCount).toBe(0);
    },
  );

  it('huỷ khi đang chờ thì đóng lại, bấm nhận trả 409', async () => {
    const { bookingId } = await guestOrder(a);
    await cancel(a.tokens.LT, bookingId).expect(200);
    expect((await view(a, bookingId)).ack).toMatchObject({
      status: 'closed',
      acknowledgedAt: null,
      acknowledgedBy: null,
    });
    expect(await waiting(a)).toEqual([]);
    await acknowledge(a.tokens.LT, bookingId).expect(409);
    expect(await events(bookingId)).toEqual(['confirmed', 'cancelled']);
    expect(await ackLog(bookingId)).toEqual([]);
  });

  it('giữ chỗ hết hạn thì không chờ nhận', async () => {
    const { bookingId } = await guestOrder(a, 'held');
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [bookingId],
    );
    expect(await waiting(a)).toEqual([]);
    expect(await view(a, bookingId)).toMatchObject({
      status: 'expired',
      ack: null,
    });
    await acknowledge(a.tokens.LT, bookingId).expect(409);
  });

  it('lọc awaitingAck kết hợp được với khoảng giờ; không lọc gì thì vẫn bị từ chối', async () => {
    const { bookingId } = await guestOrder(a);
    await staffOrder(a);
    const list = async (from: number, to: number) =>
      (
        (
          await get(a.tokens.LT, '/bookings', {
            awaitingAck: true,
            from: inMinutes(from),
            to: inMinutes(to),
          }).expect(200)
        ).body as BookingView[]
      ).map((booking) => booking.bookingId);
    expect(await list(0, 60)).toEqual([bookingId]);
    expect(await list(600, 660)).toEqual([]);
    await get(a.tokens.LT, '/bookings').expect(400);
    await get(a.tokens.LT, '/bookings', { awaitingAck: false }).expect(400);
  });
});

// Hai test lặp ROUNDS vòng HTTP + database: chạy riêng đã 3-4 giây, chạy cả bộ song song thì
// quá 5 giây mặc định.
describe('bấm nhận đơn', { timeout: 30_000 }, () => {
  it.each(['CHU', 'QL', 'LT'])('%s nhận được', async (code) => {
    const { bookingId } = await guestOrder(a);
    const { body } = await acknowledge(a.tokens[code], bookingId).expect(200);
    const acknowledgedBy = { id: a.staff[code], displayName: `Ten ${code}` };
    expect(body).toEqual({
      bookingId,
      acknowledgedAt: expect.any(String),
      acknowledgedBy,
    });
    const booking = await view(a, bookingId);
    expect(booking.status).toBe('confirmed');
    expect(booking.ack).toMatchObject({
      status: 'acknowledged',
      acknowledgedAt: (body as Record<string, string>).acknowledgedAt,
      acknowledgedBy,
    });
    expect(await waiting(a)).toEqual([]);
    expect(await events(bookingId)).toEqual(['confirmed', 'acknowledged']);
    expect(await ackLog(bookingId)).toEqual([
      {
        actor_id: a.staff[code],
        details: { waitedSeconds: expect.any(Number), via: 'button' },
      },
    ]);
  });

  it('kế toán, người chưa đăng nhập và khách sạn khác không nhận được', async () => {
    const { bookingId } = await guestOrder(a);
    await acknowledge(a.tokens.KT, bookingId).expect(403);
    await acknowledge('khong-co-phien', bookingId).expect(401);
    await acknowledge(b.tokens.CHU, bookingId).expect(404);
    await acknowledge(a.tokens.LT, UNKNOWN).expect(404);
    await acknowledge(a.tokens.LT, 'khong-phai-id').expect(400);
    expect(await waiting(b)).toEqual([]);
    expect(await waiting(a)).toEqual([bookingId]);
    expect(await events(bookingId)).toEqual(['confirmed']);
    expect(await ackLog(bookingId)).toEqual([]);
  });

  it('hai người bấm cùng lúc: một người được ghi, cả hai thấy cùng kết quả', async () => {
    for (let round = 0; round < ROUNDS; round++) {
      const { bookingId } = await guestOrder(a);
      const [one, two] = await Promise.all([
        acknowledge(a.tokens.LT, bookingId).expect(200),
        acknowledge(a.tokens.QL, bookingId).expect(200),
      ]);
      expect(one.body).toEqual(two.body);
      const again = await acknowledge(a.tokens.CHU, bookingId).expect(200);
      expect(again.body).toEqual(one.body);
      const log = await ackLog(bookingId);
      expect(log).toHaveLength(1);
      expect(log[0].actor_id).toBe(
        (one.body as Acknowledgement).acknowledgedBy.id,
      );
      expect(await events(bookingId)).toEqual(['confirmed', 'acknowledged']);
      await cancel(a.tokens.LT, bookingId).expect(200); // trả phòng cho vòng sau
    }
  });

  it('nhận và huỷ cùng lúc: không deadlock, kết quả khớp với thứ tự', async () => {
    for (let round = 0; round < ROUNDS; round++) {
      const { bookingId } = await guestOrder(a);
      const calls = [
        () => acknowledge(a.tokens.LT, bookingId),
        () => cancel(a.tokens.QL, bookingId),
      ];
      // Đổi bên gửi trước để cả hai thứ tự đều có cơ hội xảy ra.
      if (round % 2) calls.reverse();
      const started = Date.now();
      const responses = await Promise.all(calls.map((call) => call()));
      // Deadlock làm PostgreSQL chờ ít nhất 1 giây rồi mới gỡ.
      expect(Date.now() - started).toBeLessThan(1000);
      if (round % 2) responses.reverse();
      const [acked, cancelled] = responses.map((r) => r.status);
      expect(cancelled).toBe(200);
      const { status, ack } = await view(a, bookingId);
      expect(status).toBe('cancelled');
      if (acked === 200) {
        expect(ack?.status).toBe('acknowledged');
        expect(await events(bookingId)).toEqual([
          'confirmed',
          'acknowledged',
          'cancelled',
        ]);
      } else {
        expect(acked).toBe(409);
        expect(ack?.status).toBe('closed');
        expect(await events(bookingId)).toEqual(['confirmed', 'cancelled']);
      }
    }
  });

  it('không ghi được nhật ký thì không tính là đã nhận', async () => {
    const { bookingId } = await guestOrder(a);
    vi.spyOn(app.get(AuditService), 'record').mockRejectedValue(
      new Error('hong'),
    );
    await acknowledge(a.tokens.LT, bookingId).expect(500);
    expect(await waiting(a)).toEqual([bookingId]);
    expect(await events(bookingId)).toEqual(['confirmed']);
  });
});

describe('xếp phòng, nhận phòng, chốt không đến tự tính là đã nhận', () => {
  it.each([
    ['assign', 'room_assigned'],
    ['check-in', 'checked_in'],
  ])('%s', async (action, via) => {
    const { bookingId, stayId } = await guestOrder(a);
    const path = `/booking-rooms/${stayId}/${action}`;
    const body = { roomId: a.rooms[0] };
    await post(a.tokens.QL, path, body).expect(200);
    await post(a.tokens.LT, path, body).expect(200);
    expect((await view(a, bookingId)).ack).toMatchObject({
      status: 'acknowledged',
      acknowledgedBy: { id: a.staff.QL, displayName: 'Ten QL' },
    });
    expect(await events(bookingId)).toEqual(['confirmed', 'acknowledged']);
    expect(await ackLog(bookingId)).toEqual([
      {
        actor_id: a.staff.QL,
        details: { waitedSeconds: expect.any(Number), via },
      },
    ]);
  });

  it('chốt không đến', async () => {
    const { bookingId, stayId } = await guestOrder(a);
    const path = `/booking-rooms/${stayId}/no-show`;
    // Chưa tới giờ hẹn: không chốt được thì đơn vẫn chờ nhận.
    await pool.query(
      `UPDATE booking_rooms SET starts_at = now() + interval '10 minutes' WHERE id = $1`,
      [stayId],
    );
    await post(a.tokens.QL, path).expect(409);
    expect(await waiting(a)).toEqual([bookingId]);

    await pool.query(
      `UPDATE booking_rooms SET starts_at = now() - interval '5 minutes' WHERE id = $1`,
      [stayId],
    );
    await post(a.tokens.QL, path).expect(200);
    await post(a.tokens.LT, path).expect(200);
    expect(await waiting(a)).toEqual([]);
    expect((await view(a, bookingId)).ack?.acknowledgedBy?.id).toBe(a.staff.QL);
    expect(await events(bookingId)).toEqual(['confirmed', 'acknowledged']);
    expect(await ackLog(bookingId)).toEqual([
      {
        actor_id: a.staff.QL,
        details: { waitedSeconds: expect.any(Number), via: 'no_show' },
      },
    ]);
  });

  it('đã bấm nhận rồi mới xếp phòng thì giữ người nhận đầu tiên', async () => {
    const { bookingId, stayId } = await guestOrder(a);
    await acknowledge(a.tokens.LT, bookingId).expect(200);
    await post(a.tokens.QL, `/booking-rooms/${stayId}/assign`, {
      roomId: a.rooms[0],
    }).expect(200);
    expect((await view(a, bookingId)).ack?.acknowledgedBy?.id).toBe(a.staff.LT);
    expect(await ackLog(bookingId)).toHaveLength(1);
  });

  it('xếp phòng thất bại thì đơn vẫn chờ nhận', async () => {
    const first = await guestOrder(a);
    const second = await guestOrder(a);
    const body = { roomId: a.rooms[0] };
    await post(
      a.tokens.LT,
      `/booking-rooms/${first.stayId}/assign`,
      body,
    ).expect(200);
    await post(
      a.tokens.LT,
      `/booking-rooms/${second.stayId}/assign`,
      body,
    ).expect(409);
    expect(await waiting(a)).toEqual([second.bookingId]);
    expect(await ackLog(second.bookingId)).toEqual([]);
  });

  // Giữ khoá đơn để các request xếp hàng đúng thứ tự, nhờ vậy thứ tự nào cũng được thử.
  it.each([
    ['nhận, huỷ, nhận phòng', 'ack cancel checkIn', [200, 200, 409], 'button'],
    ['nhận, nhận phòng, huỷ', 'ack checkIn cancel', [200, 200, 409], 'button'],
    [
      'nhận phòng, nhận, huỷ',
      'checkIn ack cancel',
      [200, 200, 409],
      'checked_in',
    ],
    [
      'nhận phòng, huỷ, nhận',
      'checkIn cancel ack',
      [200, 409, 200],
      'checked_in',
    ],
    ['huỷ, nhận, nhận phòng', 'cancel ack checkIn', [200, 409, 409], null],
    ['huỷ, nhận phòng, nhận', 'cancel checkIn ack', [200, 409, 409], null],
  ])('xếp hàng chờ khoá theo thứ tự %s', async (_, order, expected, via) => {
    const { bookingId, stayId } = await guestOrder(a);
    const calls: Record<string, () => request.Test> = {
      ack: () => acknowledge(a.tokens.LT, bookingId),
      cancel: () => cancel(a.tokens.CHU, bookingId),
      checkIn: () =>
        post(a.tokens.QL, `/booking-rooms/${stayId}/check-in`, {
          roomId: a.rooms[0],
        }),
    };
    const running: Promise<request.Response>[] = [];
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query('SELECT 1 FROM bookings WHERE id = $1 FOR UPDATE', [
        bookingId,
      ]);
      for (const name of order.split(' ')) {
        running.push(Promise.resolve(calls[name]()));
        await vi.waitFor(
          async () => {
            const { rowCount } = await pool.query(
              `SELECT 1 FROM pg_stat_activity
               WHERE datname = current_database() AND wait_event_type = 'Lock'`,
            );
            expect(rowCount).toBe(running.length);
          },
          { timeout: 5000 },
        );
      }
    } finally {
      await client.query('COMMIT');
      client.release();
    }
    const started = Date.now();
    const statuses = (await Promise.all(running)).map((res) => res.status);
    // Deadlock làm PostgreSQL chờ ít nhất 1 giây rồi mới gỡ.
    expect(Date.now() - started).toBeLessThan(1000);
    expect(statuses).toEqual(expected);

    const cancelled = expected[order.split(' ').indexOf('cancel')] === 200;
    expect(await view(a, bookingId)).toMatchObject({
      status: cancelled ? 'cancelled' : 'confirmed',
      ack: { status: via ? 'acknowledged' : 'closed' },
    });
    expect(await events(bookingId)).toEqual([
      'confirmed',
      ...(via ? ['acknowledged'] : []),
      ...(cancelled ? ['cancelled'] : []),
    ]);
    expect((await ackLog(bookingId)).map((row) => row.details.via)).toEqual(
      via ? [via] : [],
    );
  });
});

describe('ràng buộc trong database', () => {
  it('đã nhận hoặc đã đóng thì không quay lại', async () => {
    const one = await guestOrder(a);
    const two = await guestOrder(a);
    await acknowledge(a.tokens.LT, one.bookingId).expect(200);
    await cancel(a.tokens.LT, two.bookingId).expect(200);
    for (const { bookingId } of [one, two]) {
      await expect(
        pool.query(
          `UPDATE booking_acks SET status = 'waiting', acknowledged_at = NULL,
             acknowledged_by = NULL WHERE booking_id = $1`,
          [bookingId],
        ),
      ).rejects.toThrow('Nhan don khong duoc chuyen');
    }
  });

  it('không ghi được người nhận thuộc khách sạn khác, hoặc thiếu người nhận', async () => {
    const { bookingId } = await guestOrder(a);
    const mark = (staffId: string | null) =>
      pool.query(
        `UPDATE booking_acks SET status = 'acknowledged', acknowledged_at = now(),
           acknowledged_by = $2 WHERE booking_id = $1`,
        [bookingId, staffId],
      );
    await expect(mark(b.staff.LT)).rejects.toThrow('foreign key');
    await expect(mark(null)).rejects.toThrow(
      'booking_acks_acknowledged_fields',
    );
  });
});
