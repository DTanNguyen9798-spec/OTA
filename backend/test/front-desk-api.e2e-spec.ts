import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AuditService } from '../src/audit/audit.service.js';
import type {
  BookingView,
  RoomView,
} from '../src/booking/booking-list.service.js';
import type { StayState } from '../src/booking/front-desk.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const NICKNAME = 'Gau Truc';
const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';

interface Hotel {
  id: string;
  staff: Record<string, string>;
  tokens: Record<string, string>;
  types: Record<string, string>;
  rooms: Record<string, string>;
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
const act = (hotel: Hotel, stayId: string, action: string, body?: object) =>
  post(hotel.tokens.LT, `/booking-rooms/${stayId}/${action}`, body);

async function hold(
  hotel: Hotel,
  from: number,
  to: number,
  { type = 'STANDARD', channel = 'zalo', rooms = 1 } = {},
) {
  const response = await post(hotel.tokens.LT, '/bookings', {
    channelCode: channel,
    guestNickname: NICKNAME,
    rooms: Array.from({ length: rooms }, () => ({
      roomTypeId: hotel.types[type],
      stayType: 'hour',
      startsAt: inMinutes(from),
      endsAt: inMinutes(to),
    })),
  }).expect(201);
  return (response.body as { bookingId: string }).bookingId;
}

/** Booking đã xác nhận, chưa xếp phòng. Phút tính từ bây giờ. */
async function booked(
  hotel: Hotel,
  from: number,
  to: number,
  options: { type?: string; rooms?: number; channel?: string } = {},
) {
  const bookingId = await hold(hotel, from, to, options);
  await post(hotel.tokens.LT, `/bookings/${bookingId}/confirm`).expect(200);
  const { rows } = await pool.query<{ id: string }>(
    'SELECT id FROM booking_rooms WHERE booking_id = $1',
    [bookingId],
  );
  return { bookingId, stayId: rows[0].id, stayIds: rows.map((r) => r.id) };
}

async function checkedIn(
  hotel: Hotel,
  roomCode: string,
  from = -30,
  to = 90,
  type = 'STANDARD',
) {
  const stay = await booked(hotel, from, to, { type });
  await act(hotel, stay.stayId, 'check-in', {
    roomId: hotel.rooms[roomCode],
  }).expect(200);
  return stay;
}

/** Nhận phòng rồi kéo lùi giờ, để khách thành quá giờ. */
async function overdueIn(hotel: Hotel, roomCode: string) {
  const stay = await checkedIn(hotel, roomCode);
  await pool.query(
    `UPDATE booking_rooms SET starts_at = now() - interval '3 hours',
       checked_in_at = now() - interval '3 hours', ends_at = now() - interval '1 hour'
     WHERE id = $1`,
    [stay.stayId],
  );
  return stay;
}

async function roomView(hotel: Hotel, code: string) {
  const response = await get(hotel.tokens.LT, '/rooms').expect(200);
  return (response.body as RoomView[]).find((r) => r.code === code)!;
}
const listed = async (hotel: Hotel, query: object) => {
  const response = await get(hotel.tokens.LT, '/bookings', query).expect(200);
  return response.body as BookingView[];
};
const statusOf = async (stayId: string) =>
  (
    await pool.query<{ status: string }>(
      'SELECT status FROM booking_rooms WHERE id = $1',
      [stayId],
    )
  ).rows[0].status;

async function auditLog() {
  const { rows } = await pool.query<{
    hotel_id: string;
    actor_id: string;
    action: string;
    target_id: string;
    details: Record<string, unknown>;
  }>(
    `SELECT hotel_id, actor_id, action, target_id, details
     FROM audit_log WHERE action LIKE 'booking.%' ORDER BY id`,
  );
  return rows;
}
const actions = async () => (await auditLog()).map((r) => r.action);

/** Số đếm tồn phòng phải khớp với tính lại từ đầu. */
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
}

async function addHotel(code: string, passwordHash: string): Promise<Hotel> {
  const { rows } = await pool.query<{ id: string }>(
    'INSERT INTO hotels (name, code) VALUES ($1, $1) RETURNING id',
    [code],
  );
  const id = rows[0].id;
  const staff = await pool.query<{ id: string; code: string }>(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     SELECT $1, c, c, r, $2, false FROM (VALUES
       ('CHU', 'owner'), ('QL', 'manager'), ('LT', 'receptionist'), ('KT', 'accountant')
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

afterEach(async () => {
  vi.restoreAllMocks();
  await expectInventoryExact();
});

describe('phân quyền', () => {
  const calls: [string, (token: string) => request.Test][] = [
    ['danh sách phòng', (t) => get(t, '/rooms')],
    ['danh sách booking', (t) => get(t, '/bookings', { unsettled: true })],
    ['chi tiết booking', (t) => get(t, `/bookings/${UNKNOWN}`)],
    [
      'khách tại quầy',
      (t) =>
        post(t, '/bookings/walk-in', {
          roomId: a.rooms['102'],
          stayType: 'hour',
          endsAt: inMinutes(120),
        }),
    ],
    [
      'xếp phòng',
      (t) =>
        post(t, `/booking-rooms/${UNKNOWN}/assign`, { roomId: a.rooms['102'] }),
    ],
    ['nhận phòng', (t) => post(t, `/booking-rooms/${UNKNOWN}/check-in`)],
    ['trả phòng', (t) => post(t, `/booking-rooms/${UNKNOWN}/check-out`)],
    [
      'gia hạn',
      (t) =>
        post(t, `/booking-rooms/${UNKNOWN}/extend`, { endsAt: inMinutes(60) }),
    ],
    ['không đến', (t) => post(t, `/booking-rooms/${UNKNOWN}/no-show`)],
    [
      'gợi ý phòng',
      (t) => get(t, `/booking-rooms/${UNKNOWN}/room-suggestions`),
    ],
  ];

  it.each(calls)(
    '%s: kế toán và người chưa đăng nhập bị chặn',
    async (_, call) => {
      await call(a.tokens.KT).expect(403);
      await call('khong-co-phien').expect(401);
      expect((await pool.query('SELECT 1 FROM bookings')).rowCount).toBe(0);
      expect(await auditLog()).toEqual([]);
    },
  );
});

describe('một lượt ở từ đầu đến cuối', () => {
  it('xếp phòng, nhận, gia hạn, trả; nhật ký ghi đúng người và không có biệt danh', async () => {
    const { bookingId, stayId } = await booked(a, -5, 60);
    const path = `/booking-rooms/${stayId}`;
    const roomId = a.rooms['102'];
    await post(a.tokens.QL, `${path}/assign`, { roomId }).expect(200);
    expect(await roomView(a, '102')).toMatchObject({
      state: 'awaiting',
      current: null,
      next: { bookingRoomId: stayId, guestNickname: NICKNAME },
    });

    const arrived = await post(a.tokens.LT, `${path}/check-in`).expect(200);
    expect(arrived.body).toMatchObject({ status: 'checked_in', roomId });
    const before = (arrived.body as StayState).endsAt;
    const endsAt = inMinutes(120);
    await post(a.tokens.CHU, `${path}/extend`, { endsAt }).expect(200);
    expect(await roomView(a, '102')).toMatchObject({
      state: 'occupied',
      current: { bookingRoomId: stayId, endsAt },
      next: null,
    });

    const left = await post(a.tokens.LT, `${path}/check-out`).expect(200);
    expect(left.body).toMatchObject({ status: 'checked_out', roomId });
    expect(await roomView(a, '102')).toMatchObject({
      state: 'free',
      current: null,
    });

    const log = (await auditLog()).slice(2); // bỏ giữ chỗ và xác nhận
    const row = (staff: string, action: string, details: object) => ({
      hotel_id: a.id,
      actor_id: a.staff[staff],
      action: `booking.${action}`,
      target_id: bookingId,
      details: { bookingRoomId: stayId, ...details },
    });
    expect(log).toEqual([
      row('QL', 'room_assigned', { fromRoomId: null, toRoomId: roomId }),
      row('LT', 'checked_in', { roomId, fromStatus: 'reserved' }),
      row('CHU', 'extended', { fromEndsAt: before, toEndsAt: endsAt }),
      row('LT', 'checked_out', {
        roomId,
        overdue: false,
        cleaningRush: false,
      }),
    ]);
    expect(JSON.stringify(await auditLog())).not.toContain(NICKNAME);
  });

  it('bấm lại thì vẫn thành công, không cộng thêm giờ và không ghi thêm nhật ký', async () => {
    const { stayId } = await booked(a, -5, 60);
    const roomId = a.rooms['102'];
    const endsAt = inMinutes(120);
    for (const [action, body] of [
      ['assign', { roomId }],
      ['check-in', { roomId }],
      ['extend', { endsAt }],
      ['check-out', undefined],
    ] as const) {
      const first = await act(a, stayId, action, body).expect(200);
      const second = await act(a, stayId, action, body).expect(200);
      expect(second.body).toEqual(first.body);
    }
    expect((await actions()).slice(2)).toHaveLength(4);
  });

  it('không ghi được nhật ký thì thao tác cũng không được lưu', async () => {
    const { stayId } = await booked(a, -5, 60);
    vi.spyOn(
      app.get(AuditService, { strict: false }),
      'record',
    ).mockRejectedValue(new Error('nhat ky hong'));
    const roomId = a.rooms['102'];
    await act(a, stayId, 'check-in', { roomId }).expect(500);
    await act(a, stayId, 'no-show').expect(500);
    await post(a.tokens.LT, '/bookings/walk-in', {
      roomId,
      stayType: 'hour',
      endsAt: inMinutes(60),
    }).expect(500);
    expect(await statusOf(stayId)).toBe('reserved');
    expect((await pool.query('SELECT 1 FROM bookings')).rowCount).toBe(1);
  });
});

describe('xếp và nhận phòng', () => {
  it('phòng đang có khách thì 409, khách mới vẫn ở trạng thái chờ', async () => {
    await checkedIn(a, '102');
    const { stayId } = await booked(a, -5, 60);
    const before = await auditLog();
    for (const action of ['assign', 'check-in']) {
      await act(a, stayId, action, { roomId: a.rooms['102'] }).expect(409);
    }
    expect(await statusOf(stayId)).toBe('reserved');
    expect(await auditLog()).toEqual(before);
  });

  it('khách trước quá giờ chưa trả thì chưa nhận được khách sau, trả xong thì được', async () => {
    const previous = await overdueIn(a, '102');
    const { stayId } = await booked(a, -5, 60);
    await act(a, stayId, 'assign', { roomId: a.rooms['102'] }).expect(200);
    expect(await roomView(a, '102')).toMatchObject({
      state: 'overdue',
      current: { bookingRoomId: previous.stayId },
      next: { bookingRoomId: stayId },
    });
    await act(a, stayId, 'check-in').expect(409);
    await act(a, previous.stayId, 'check-out').expect(200);
    await act(a, stayId, 'check-in').expect(200);
    expect((await auditLog()).at(-2)?.details).toMatchObject({ overdue: true });
  });

  it('xếp sang hạng khác thì trả lại chỗ cho hạng đã bán', async () => {
    const { stayId } = await booked(a, 60, 120);
    const free = async () => {
      const response = await get(a.tokens.LT, '/bookings/availability', {
        startsAt: inMinutes(60),
        endsAt: inMinutes(120),
      }).expect(200);
      const rows = response.body as { code: string; available: number }[];
      return Object.fromEntries(rows.map((r) => [r.code, r.available]));
    };
    expect(await free()).toEqual({ STANDARD: 1, DELUXE: 1 });
    await act(a, stayId, 'assign', { roomId: a.rooms['101'] }).expect(200);
    expect(await free()).toEqual({ STANDARD: 2, DELUXE: 0 });
  });

  it('chưa chọn phòng thì 400; booking chưa xác nhận, đã huỷ hoặc hết giờ thì 409', async () => {
    const roomId = a.rooms['102'];
    const waiting = await booked(a, -5, 60);
    await act(a, waiting.stayId, 'check-in').expect(400);

    const heldId = await hold(a, -5, 60);
    const { rows } = await pool.query<{ id: string }>(
      'SELECT id FROM booking_rooms WHERE booking_id = $1',
      [heldId],
    );
    await act(a, rows[0].id, 'assign', { roomId }).expect(409);
    await act(a, rows[0].id, 'check-in', { roomId }).expect(409);
    await post(a.tokens.LT, `/bookings/${heldId}/cancel`).expect(200);
    await act(a, rows[0].id, 'check-in', { roomId }).expect(409);

    const late = await booked(a, -120, -60);
    await act(a, late.stayId, 'check-in', { roomId }).expect(409);
  });

  it('khách đã nhận phòng thì không đổi phòng bằng xếp hay nhận phòng', async () => {
    const { stayId } = await checkedIn(a, '102');
    for (const action of ['assign', 'check-in']) {
      await act(a, stayId, action, { roomId: a.rooms['202'] }).expect(409);
    }
    expect(await roomView(a, '102')).toMatchObject({ state: 'occupied' });
  });

  it('nhiều người cùng đưa khách vào một phòng thì đúng một người được', async () => {
    const stays = [
      await booked(a, -5, 60),
      await booked(a, -5, 60),
      await booked(a, -5, 60, { type: 'DELUXE' }),
    ];
    for (const { stayId } of stays.slice(0, 2)) {
      await act(a, stayId, 'assign', { roomId: a.rooms['102'] });
    }
    await act(a, stays[2].stayId, 'assign', { roomId: a.rooms['101'] });
    const started = Date.now();
    const responses = await Promise.all(
      stays.flatMap(({ stayId }) =>
        ['102', '102'].map((code) =>
          act(a, stayId, 'check-in', { roomId: a.rooms[code] }),
        ),
      ),
    );
    // Deadlock làm PostgreSQL chờ ít nhất 1 giây rồi mới gỡ.
    expect(Date.now() - started).toBeLessThan(1000);
    expect(responses.map((r) => r.status).filter((s) => s >= 500)).toEqual([]);
    const { rowCount } = await pool.query(
      `SELECT 1 FROM booking_rooms WHERE status = 'checked_in'`,
    );
    expect(rowCount).toBe(1);
    expect(
      (await actions()).filter((x) => x === 'booking.checked_in'),
    ).toHaveLength(1);
  });

  it('nhận phòng chéo hạng cùng lúc thì không deadlock', async () => {
    // Khách STANDARD vào phòng DELUXE và ngược lại: hai bên cần cùng hai hạng.
    // Thêm một phòng DELUXE để cả hai khách đều còn chỗ.
    await pool.query(
      `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, '901')`,
      [a.id, a.types.DELUXE],
    );
    for (let round = 0; round < 10; round++) {
      const one = await booked(a, -5, 60);
      const two = await booked(a, -5, 60, { type: 'DELUXE' });
      const started = Date.now();
      await Promise.all([
        act(a, one.stayId, 'check-in', { roomId: a.rooms['101'] }).expect(200),
        act(a, two.stayId, 'check-in', { roomId: a.rooms['102'] }).expect(200),
      ]);
      expect(Date.now() - started).toBeLessThan(1000);
      for (const { stayId } of [one, two]) {
        await act(a, stayId, 'check-out').expect(200);
      }
    }
    await pool.query(`DELETE FROM rooms WHERE hotel_id = $1 AND code = '901'`, [
      a.id,
    ]);
  });
});

describe('xếp hàng chờ khoá', () => {
  /** Giữ khoá mọi hạng của khách sạn A, để các request xếp hàng đúng thứ tự gửi. */
  async function queued(...calls: (() => request.Test)[]) {
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(
        'SELECT 1 FROM room_types WHERE hotel_id = $1 ORDER BY id FOR UPDATE',
        [a.id],
      );
      const running: Promise<request.Response>[] = [];
      for (const call of calls) {
        running.push(Promise.resolve(call()));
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
      await client.query('COMMIT');
      return (await Promise.all(running)).map((r) => r.status);
    } finally {
      client.release();
    }
  }

  it('khách trước trả xong thì khách sau đang chờ nhận được, không bị báo trùng oan', async () => {
    const previous = await checkedIn(a, '102', -60, 30);
    const next = await booked(a, -5, 60);
    expect(
      await queued(
        () => act(a, previous.stayId, 'check-out'),
        () => act(a, next.stayId, 'check-in', { roomId: a.rooms['102'] }),
      ),
    ).toEqual([200, 200]);
  });

  it('khách trước trả xong thì khách đang chờ chuyển phòng cũng sang được', async () => {
    const previous = await checkedIn(a, '102', -60, 30);
    const moving = await checkedIn(a, '202');
    expect(
      await queued(
        () => act(a, previous.stayId, 'check-out'),
        () => act(a, moving.stayId, 'move', { roomId: a.rooms['102'] }),
      ),
    ).toEqual([200, 200]);
  });

  it('chuyển phòng gửi lên khi đang nhận phòng thì không lỗi 500', async () => {
    const { stayId } = await booked(a, -5, 60);
    expect(
      await queued(
        () => act(a, stayId, 'check-in', { roomId: a.rooms['102'] }),
        () => act(a, stayId, 'move', { roomId: a.rooms['202'] }),
      ),
    ).toEqual([200, 200]);
  });

  /**
   * Như đổi hạng phòng (RoomSetupService.updateRoom): giữ khoá các hạng, chuyển phòng 202 sang
   * DELUXE, request gửi lên chờ khoá rồi mới commit. Request đã tìm hạng cũ trước lúc chờ.
   */
  async function retypedWhileQueued(call: () => request.Test) {
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(
        'SELECT 1 FROM room_types WHERE hotel_id = $1 ORDER BY id FOR NO KEY UPDATE',
        [a.id],
      );
      await client.query('UPDATE rooms SET room_type_id = $2 WHERE id = $1', [
        a.rooms['202'],
        a.types.DELUXE,
      ]);
      const running = Promise.resolve(call());
      await vi.waitFor(
        async () => {
          const { rowCount } = await pool.query(
            `SELECT 1 FROM pg_stat_activity
             WHERE datname = current_database() AND wait_event_type = 'Lock'`,
          );
          expect(rowCount).toBe(1);
        },
        { timeout: 5000 },
      );
      await client.query('COMMIT');
      return await running;
    } finally {
      client.release();
    }
  }
  /** Trả phòng 202 về STANDARD. Xoá booking trước: phòng có lượt ở thì không đổi hạng được. */
  async function restoreRoom202() {
    await pool.query(`
      ALTER TABLE audit_log DISABLE TRIGGER audit_log_append_only;
      TRUNCATE bookings, room_availability, room_block_usage, audit_log CASCADE;
      ALTER TABLE audit_log ENABLE TRIGGER audit_log_append_only;`);
    await pool.query('UPDATE rooms SET room_type_id = $2 WHERE id = $1', [
      a.rooms['202'],
      a.types.STANDARD,
    ]);
  }
  const roomChanged = (response: request.Response) => {
    expect(response.status).toBe(409);
    expect(response.body).toMatchObject({ errorCode: 'room_changed' });
  };

  describe('phòng vừa đổi hạng trong lúc chờ khoá', () => {
    afterEach(restoreRoom202);

    it('khách tại quầy 409 room_changed, không tạo gì', async () => {
      roomChanged(
        await retypedWhileQueued(() =>
          post(a.tokens.LT, '/bookings/walk-in', {
            roomId: a.rooms['202'],
            stayType: 'hour',
            endsAt: inMinutes(120),
          }),
        ),
      );
      const { rowCount } = await pool.query('SELECT 1 FROM bookings');
      expect(rowCount).toBe(0);
    });

    it.each(['assign', 'check-in'])('%s 409 room_changed', async (action) => {
      const { stayId } = await booked(a, -5, 60);
      roomChanged(
        await retypedWhileQueued(() =>
          act(a, stayId, action, { roomId: a.rooms['202'] }),
        ),
      );
      const { rows } = await pool.query<{ status: string; roomId: null }>(
        'SELECT status, room_id AS "roomId" FROM booking_rooms WHERE id = $1',
        [stayId],
      );
      expect(rows[0]).toEqual({ status: 'reserved', roomId: null });
    });

    it('chuyển phòng 409 room_changed, khách ở nguyên', async () => {
      const { stayId } = await checkedIn(a, '102');
      roomChanged(
        await retypedWhileQueued(() =>
          act(a, stayId, 'move', { roomId: a.rooms['202'] }),
        ),
      );
      expect(await statusOf(stayId)).toBe('checked_in');
    });
  });

  it('xác nhận, huỷ và nhả giữ chỗ quá hạn đều khoá hạng trước khi sửa tồn phòng', async () => {
    const confirming = await hold(a, 60, 120);
    expect(
      await queued(() => post(a.tokens.LT, `/bookings/${confirming}/confirm`)),
    ).toEqual([200]);
    expect(
      await queued(() => post(a.tokens.LT, `/bookings/${confirming}/cancel`)),
    ).toEqual([200]);
    const expired = await hold(a, 60, 120);
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [expired],
    );
    expect(
      await queued(() => get(a.tokens.LT, `/bookings/${expired}`)),
    ).toEqual([200]);
  });
});

describe('trả phòng', () => {
  it('khách đã chuyển phòng mà bấm trả ở lượt cũ thì 409, khách vẫn đang ở phòng mới', async () => {
    const { stayId } = await checkedIn(a, '102');
    const moved = await act(a, stayId, 'move', {
      roomId: a.rooms['202'],
    }).expect(200);
    await act(a, stayId, 'check-out').expect(409);
    expect(await roomView(a, '202')).toMatchObject({ state: 'occupied' });
    const { bookingRoomId } = moved.body as { bookingRoomId: string };
    await act(a, bookingRoomId, 'check-out').expect(200);
  });

  it('khách chưa nhận phòng thì 409', async () => {
    const { stayId } = await booked(a, -5, 60);
    await act(a, stayId, 'check-out').expect(409);
  });
});

describe('gợi ý phòng', () => {
  const suggestions = (hotel: Hotel, stayId: string) =>
    get(hotel.tokens.LT, `/booking-rooms/${stayId}/room-suggestions`);

  it('gợi ý phòng khách cùng tên đang ở cho lượt chưa xếp, không tự xếp', async () => {
    await checkedIn(a, '102', -30, 90);
    const next = await booked(a, 120, 240);
    const log = await auditLog();
    const response = await suggestions(a, next.stayId).expect(200);
    expect(response.headers['cache-control']).toBe('no-store');
    expect(response.body).toEqual([
      { roomId: a.rooms['102'], roomCode: '102' },
    ]);
    expect(await auditLog()).toEqual(log);
    expect(
      (
        await pool.query('SELECT room_id FROM booking_rooms WHERE id = $1', [
          next.stayId,
        ])
      ).rows[0].room_id,
    ).toBeNull();

    // Đã xếp phòng thì không gợi ý nữa.
    await act(a, next.stayId, 'assign', { roomId: a.rooms['202'] }).expect(200);
    expect((await suggestions(a, next.stayId).expect(200)).body).toEqual([]);
  });

  it('chỉ gợi ý phòng khách trả trong vòng 24 giờ trước giờ vào mới', async () => {
    await checkedIn(a, '102', -30, 90);
    const within = await booked(a, 90 + 23 * 60, 90 + 24 * 60);
    const beyond = await booked(a, 90 + 25 * 60, 90 + 26 * 60);
    expect((await suggestions(a, within.stayId).expect(200)).body).toEqual([
      { roomId: a.rooms['102'], roomCode: '102' },
    ]);
    expect((await suggestions(a, beyond.stayId).expect(200)).body).toEqual([]);
  });

  describe('ẩn danh', () => {
    const setPrivacy = async (
      hotelAnonymous: boolean,
      appAnonymous: boolean,
    ) => {
      await pool.query('UPDATE hotels SET guest_anonymous = $1 WHERE id = $2', [
        hotelAnonymous,
        a.id,
      ]);
      await pool.query(
        'UPDATE platform_settings SET guest_app_anonymous = $1',
        [appAnonymous],
      );
    };
    afterEach(() => setPrivacy(true, true));

    /** Khách chỉ có họ tên (không biệt danh): đang ở 102, có thêm đơn mới chưa xếp. */
    async function sameFullName(channels: [string, string] = ['zalo', 'zalo']) {
      const current = await booked(a, -30, 90, { channel: channels[0] });
      await act(a, current.stayId, 'check-in', {
        roomId: a.rooms['102'],
      }).expect(200);
      const next = await booked(a, 120, 240, { channel: channels[1] });
      for (const [{ bookingId }, name] of [
        [current, 'Nguyễn Văn Mẫu'],
        [next, ' nguyễn  văn mẫu'],
      ] as const) {
        await pool.query(
          `UPDATE bookings SET guest_nickname = NULL, guest_full_name = $2 WHERE id = $1`,
          [bookingId, name],
        );
      }
      return next.stayId;
    }
    const room102 = () => [{ roomId: a.rooms['102'], roomCode: '102' }];

    it('tắt ẩn danh thì so được theo họ tên', async () => {
      await setPrivacy(false, false);
      const stayId = await sameFullName();
      expect((await suggestions(a, stayId).expect(200)).body).toEqual(
        room102(),
      );
    });

    it('bật ẩn danh thì không so theo họ tên khách sạn không được thấy', async () => {
      const stayId = await sameFullName();
      await setPrivacy(true, false);
      expect((await suggestions(a, stayId).expect(200)).body).toEqual([]);
      await setPrivacy(true, true);
      expect((await suggestions(a, stayId).expect(200)).body).toEqual([]);
    });

    it.each([
      ['đơn mới', ['zalo', 'direct']],
      ['đơn đang ở', ['direct', 'zalo']],
    ] as const)(
      'đơn app Khách đang ẩn họ tên thì không so họ tên (%s)',
      async (_, channels) => {
        await setPrivacy(false, true);
        const stayId = await sameFullName([...channels]);
        expect((await suggestions(a, stayId).expect(200)).body).toEqual([]);
        // Tắt nút app Khách thì họ tên lại thấy được, so được.
        await setPrivacy(false, false);
        expect((await suggestions(a, stayId).expect(200)).body).toEqual(
          room102(),
        );
      },
    );

    it('biệt danh vẫn so được khi đang ẩn danh', async () => {
      await checkedIn(a, '102', -30, 90);
      const next = await booked(a, 120, 240);
      expect((await suggestions(a, next.stayId).expect(200)).body).toEqual(
        room102(),
      );
    });
  });

  it('lượt ở của khách sạn khác hoặc không tồn tại thì 404, id sai thì 400', async () => {
    await checkedIn(a, '102', -30, 90);
    const next = await booked(a, 120, 240);
    await suggestions(b, next.stayId).expect(404);
    await suggestions(a, UNKNOWN).expect(404);
    await suggestions(a, 'khong-phai-id').expect(400);
  });
});

describe('gia hạn', () => {
  it('trùng khách sau đã xếp phòng thì 409, giờ ra giữ nguyên', async () => {
    const { stayId } = await checkedIn(a, '102', -30, 60);
    const next = await booked(a, 90, 150);
    await act(a, next.stayId, 'assign', { roomId: a.rooms['102'] }).expect(200);
    const before = await roomView(a, '102');
    const log = await auditLog();
    await act(a, stayId, 'extend', { endsAt: inMinutes(100) }).expect(409);
    expect(await roomView(a, '102')).toEqual(before);
    expect(await auditLog()).toEqual(log);
    await act(a, stayId, 'extend', { endsAt: inMinutes(80) }).expect(200);
  });

  it('hạng đã bán hết cho khách chưa xếp phòng thì cũng 409', async () => {
    const { stayId } = await checkedIn(a, '102', -30, 60);
    await booked(a, 120, 240, { rooms: 2 });
    await act(a, stayId, 'extend', { endsAt: inMinutes(180) }).expect(409);
  });

  it('khách quá giờ gia hạn được, nhưng giờ ra mới phải sau bây giờ', async () => {
    const { stayId } = await overdueIn(a, '102');
    await act(a, stayId, 'extend', { endsAt: inMinutes(-10) }).expect(400);
    await act(a, stayId, 'extend', { endsAt: inMinutes(60) }).expect(200);
    expect(await roomView(a, '102')).toMatchObject({ state: 'occupied' });
  });

  it('khách qua đêm và theo ngày cũng gia hạn được', async () => {
    const { stayId } = await checkedIn(a, '102');
    for (const [index, type] of ['night', 'day'].entries()) {
      await pool.query(
        'UPDATE booking_rooms SET stay_type = $2 WHERE id = $1',
        [stayId, type],
      );
      await act(a, stayId, 'extend', {
        endsAt: inMinutes(120 + index * 60),
      }).expect(200);
    }
  });

  it('giờ ra sớm hơn thì 400, chưa nhận phòng thì 409', async () => {
    const { stayId } = await checkedIn(a, '102');
    await act(a, stayId, 'extend', { endsAt: inMinutes(30) }).expect(400);
    const waiting = await booked(a, -5, 60);
    await act(a, waiting.stayId, 'extend', {
      endsAt: inMinutes(120),
    }).expect(409);
  });
});

describe('khách không đến', () => {
  it('nhả phòng ngay, khách đến muộn vẫn nhận được nếu phòng còn trống', async () => {
    const { stayId } = await booked(a, -5, 60);
    await act(a, stayId, 'assign', { roomId: a.rooms['102'] }).expect(200);
    await act(a, stayId, 'no-show').expect(200);
    await act(a, stayId, 'no-show').expect(200);
    expect(await roomView(a, '102')).toMatchObject({
      state: 'free',
      next: null,
    });
    await act(a, stayId, 'check-in').expect(200);
    const log = await auditLog();
    expect(log.slice(-2)).toMatchObject([
      { action: 'booking.no_show', actor_id: a.staff.LT },
      { action: 'booking.checked_in', details: { fromStatus: 'no_show' } },
    ]);
  });

  it('phòng đã có khách khác thì khách đến muộn phải chọn phòng khác', async () => {
    const { stayId } = await booked(a, -5, 60);
    await act(a, stayId, 'assign', { roomId: a.rooms['102'] }).expect(200);
    await act(a, stayId, 'no-show').expect(200);
    await checkedIn(a, '102');
    await act(a, stayId, 'check-in').expect(409);
    await act(a, stayId, 'check-in', { roomId: a.rooms['202'] }).expect(200);
  });

  it('chưa tới giờ hẹn hoặc khách đã nhận phòng thì 409', async () => {
    const early = await booked(a, 10, 60);
    await act(a, early.stayId, 'no-show').expect(409);
    const { stayId } = await checkedIn(a, '102');
    await act(a, stayId, 'no-show').expect(409);
  });
});

describe('khách tại quầy', () => {
  const walkIn = (hotel: Hotel, code: string, change: object = {}) =>
    post(hotel.tokens.LT, '/bookings/walk-in', {
      roomId: hotel.rooms[code],
      stayType: 'hour',
      endsAt: inMinutes(120),
      ...change,
    });

  it('tạo booking kênh tại quầy và nhận phòng luôn', async () => {
    const response = await walkIn(a, '102', { guestNickname: NICKNAME }).expect(
      201,
    );
    const body = response.body as {
      bookingId: string;
      code: string;
      bookingRoomId: string;
    };
    const detail = await get(a.tokens.LT, `/bookings/${body.bookingId}`).expect(
      200,
    );
    expect(detail.body).toMatchObject({
      bookingId: body.bookingId,
      code: body.code,
      channelCode: 'walk_in',
      channelName: 'Tại quầy',
      guestNickname: NICKNAME,
      status: 'confirmed',
      stays: [
        {
          bookingRoomId: body.bookingRoomId,
          status: 'checked_in',
          roomCode: '102',
        },
      ],
    });
    const log = await auditLog();
    expect(log).toMatchObject([
      { action: 'booking.walk_in', actor_id: a.staff.LT },
    ]);
    expect(JSON.stringify(log)).not.toContain(NICKNAME);
  });

  it('phòng bận, hết hạng hoặc giờ ra đã qua thì không để lại booking dở', async () => {
    await walkIn(a, '102').expect(201);
    await walkIn(a, '102').expect(409);
    // Phòng 202 còn trống nhưng đã bán cho khách chưa xếp phòng.
    await booked(a, 30, 90);
    await walkIn(a, '202').expect(409);
    await walkIn(a, '101', { endsAt: inMinutes(-1) }).expect(400);
    await walkIn(a, '101', { guestNickname: '0900 000 000' }).expect(400);
    expect((await pool.query('SELECT 1 FROM bookings')).rowCount).toBe(2);
  });

  it('bấm nhiều lần cùng lúc thì chỉ ra một booking', async () => {
    const responses = await Promise.all(
      Array.from({ length: 8 }, () => walkIn(a, '102')),
    );
    const statuses = responses.map((r) => r.status);
    expect(statuses.filter((s) => s === 201)).toHaveLength(1);
    expect(statuses.filter((s) => s === 409)).toHaveLength(7);
    expect((await pool.query('SELECT 1 FROM bookings')).rowCount).toBe(1);
  });

  it('giữ chỗ đã hết 10 phút không chặn khách tại quầy', async () => {
    const id = await hold(a, 10, 60, { rooms: 2 });
    await walkIn(a, '102').expect(409);
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [id],
    );
    await walkIn(a, '102').expect(201);
  });
});

describe('mã đơn', () => {
  it('mỗi booking có mã 6 ký tự không có ký tự dễ nhầm', async () => {
    const response = await post(a.tokens.LT, '/bookings', {
      channelCode: 'zalo',
      rooms: [
        {
          roomTypeId: a.types.STANDARD,
          stayType: 'hour',
          startsAt: inMinutes(60),
          endsAt: inMinutes(120),
        },
      ],
    }).expect(201);
    expect((response.body as { code: string }).code).toMatch(
      /^[A-HJKMNP-Z2-9]{6}$/,
    );
  });

  it('mã của kênh nhập lúc xác nhận, trùng thì 409 và booking vẫn chờ', async () => {
    const first = await hold(a, 60, 120, { channel: 'g2j' });
    const second = await hold(a, 60, 120, { channel: 'g2j' });
    const confirm = (id: string, externalCode: string) =>
      post(a.tokens.LT, `/bookings/${id}/confirm`, { externalCode });
    await confirm(first, ' ab-12 ').expect(200);
    await confirm(first, 'AB-12').expect(200);
    await confirm(first, 'AB-13').expect(409);
    await confirm(second, 'AB-12').expect(409);
    await confirm(second, 'nguyễn').expect(400);
    const detail = async (id: string) =>
      (await get(a.tokens.LT, `/bookings/${id}`)).body as BookingView;
    expect(await detail(first)).toMatchObject({ externalCode: 'AB-12' });
    expect(await detail(second)).toMatchObject({
      status: 'held',
      externalCode: null,
    });
    const log = await auditLog();
    expect(log.at(-1)).toMatchObject({
      action: 'booking.confirmed',
      details: { hasExternalCode: true },
    });
    expect(JSON.stringify(log)).not.toContain('AB-12');
  });

  it('kênh nhắn tin không nhận mã đơn', async () => {
    const id = await hold(a, 60, 120);
    await post(a.tokens.LT, `/bookings/${id}/confirm`, {
      externalCode: 'AB12',
    }).expect(400);
  });
});

describe('bổ sung mã đơn của kênh', () => {
  const addCode = (token: string, id: string, externalCode: string) =>
    request(app.getHttpServer())
      .put(`/bookings/${id}/external-code`)
      .set('Authorization', `Bearer ${token}`)
      .send({ externalCode });
  const detail = async (id: string) =>
    (await get(a.tokens.LT, `/bookings/${id}`)).body as BookingView;

  it('đơn đã xác nhận chưa có mã thì bổ sung được, nhật ký không chứa mã', async () => {
    const { bookingId } = await booked(a, 60, 120, { channel: 'g2j' });
    expect(
      (await addCode(a.tokens.LT, bookingId, ' bx-77 ').expect(200)).body,
    ).toEqual({ bookingId, status: 'confirmed' });
    expect(await detail(bookingId)).toMatchObject({
      status: 'confirmed',
      externalCode: 'BX-77',
    });
    const log = await auditLog();
    expect(log.at(-1)).toMatchObject({
      action: 'booking.external_code_added',
      target_id: bookingId,
      details: {},
    });
    expect(JSON.stringify(log)).not.toContain('BX-77');
  });

  it('đã có mã thì không sửa được, kể cả gửi lại đúng mã', async () => {
    const { bookingId } = await booked(a, 60, 120, { channel: 'g2j' });
    await addCode(a.tokens.LT, bookingId, 'CD-1').expect(200);
    await addCode(a.tokens.LT, bookingId, 'CD-2').expect(409);
    await addCode(a.tokens.LT, bookingId, 'CD-1').expect(409);
    expect(await detail(bookingId)).toMatchObject({ externalCode: 'CD-1' });
  });

  it('kênh không có mã thì 400, trùng mã thì 409', async () => {
    const zalo = await booked(a, 60, 120);
    await addCode(a.tokens.LT, zalo.bookingId, 'EF-1').expect(400);
    const first = await booked(a, 130, 190, { channel: 'g2j' });
    const second = await booked(a, 200, 260, { channel: 'g2j' });
    await addCode(a.tokens.LT, first.bookingId, 'EF-2').expect(200);
    await addCode(a.tokens.LT, second.bookingId, 'ef-2').expect(409);
    await addCode(a.tokens.LT, second.bookingId, 'nguyễn').expect(400);
    expect(await detail(second.bookingId)).toMatchObject({
      externalCode: null,
    });
  });

  it('đơn đang giữ hoặc đã huỷ thì từ chối, kế toán không được bổ sung', async () => {
    const held = await hold(a, 60, 120, { channel: 'g2j' });
    await addCode(a.tokens.LT, held, 'GH-1').expect(409);
    const cancelled = await booked(a, 130, 190, { channel: 'g2j' });
    await post(a.tokens.LT, `/bookings/${cancelled.bookingId}/cancel`).expect(
      200,
    );
    await addCode(a.tokens.LT, cancelled.bookingId, 'GH-2').expect(409);
    const other = await booked(a, 200, 260, { channel: 'g2j' });
    await addCode(a.tokens.KT, other.bookingId, 'GH-3').expect(403);
    await addCode(b.tokens.LT, other.bookingId, 'GH-3').expect(404);
    expect(await detail(held)).toMatchObject({ externalCode: null });
    expect(await detail(cancelled.bookingId)).toMatchObject({
      externalCode: null,
    });
    expect(await detail(other.bookingId)).toMatchObject({
      externalCode: null,
    });
    expect(await actions()).not.toContain('booking.external_code_added');
  });
});

describe('bên huỷ đơn (câu 70)', () => {
  const setBy = (token: string, id: string, cancelledBy: unknown) =>
    request(app.getHttpServer())
      .put(`/bookings/${id}/cancelled-by`)
      .set('Authorization', `Bearer ${token}`)
      .send({ cancelledBy });
  const cancelledBy = async (id: string) =>
    ((await get(a.tokens.LT, `/bookings/${id}`)).body as BookingView)
      .cancelledBy;
  const log = async () =>
    (await auditLog())
      .filter((r) => r.action.startsWith('booking.cancelled'))
      .map((r) => [r.action, r.details]);

  it('ghi bên huỷ lúc huỷ, sửa được sau đó, có nhật ký; không gửi thì chưa biết', async () => {
    const { bookingId } = await booked(a, 60, 120, { channel: 'g2j' });
    expect(await cancelledBy(bookingId)).toBeNull();
    await setBy(a.tokens.LT, bookingId, 'hotel').expect(409);
    await post(a.tokens.LT, `/bookings/${bookingId}/cancel`, {
      cancelledBy: 'hotel',
    }).expect(200);
    expect(await cancelledBy(bookingId)).toBe('hotel');
    // Huỷ lại không ghi đè.
    await post(a.tokens.LT, `/bookings/${bookingId}/cancel`, {
      cancelledBy: 'guest',
    }).expect(200);
    expect(await cancelledBy(bookingId)).toBe('hotel');
    await setBy(a.tokens.LT, bookingId, 'guest').expect(200);
    await setBy(a.tokens.LT, bookingId, 'guest').expect(200);
    expect(await cancelledBy(bookingId)).toBe('guest');
    expect(await log()).toEqual([
      ['booking.cancelled', { fromStatus: 'confirmed', cancelledBy: 'hotel' }],
      ['booking.cancelled_by_updated', { from: 'hotel', to: 'guest' }],
    ]);

    const old = await booked(a, 60, 120, { channel: 'g2j' });
    await post(a.tokens.LT, `/bookings/${old.bookingId}/cancel`).expect(200);
    expect(await cancelledBy(old.bookingId)).toBeNull();
  });

  it('kế toán 403, khách sạn khác 404, sai giá trị 400, đơn giữ chỗ không có bên huỷ', async () => {
    const { bookingId } = await booked(a, 60, 120, { channel: 'g2j' });
    await post(a.tokens.LT, `/bookings/${bookingId}/cancel`, {
      cancelledBy: 'kênh',
    }).expect(400);
    await post(a.tokens.LT, `/bookings/${bookingId}/cancel`).expect(200);
    await setBy(a.tokens.KT, bookingId, 'hotel').expect(403);
    await setBy(b.tokens.CHU, bookingId, 'hotel').expect(404);
    await setBy(a.tokens.CHU, bookingId, null).expect(400);
    const held = await hold(a, 60, 120, { channel: 'g2j' });
    await post(a.tokens.LT, `/bookings/${held}/cancel`, {
      cancelledBy: 'hotel',
    }).expect(200);
    expect(await cancelledBy(held)).toBeNull();
    await setBy(a.tokens.CHU, held, 'hotel').expect(409);
  });

  it('huỷ trong lúc máy khác đang huỷ dở: chờ xong, giữ bên huỷ của máy trước, không ghi nhật ký', async () => {
    const { bookingId } = await booked(a, 60, 120, { channel: 'g2j' });
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(
        `UPDATE bookings SET status = 'cancelled', cancelled_by = 'hotel' WHERE id = $1`,
        [bookingId],
      );
      const { rows: me } = await client.query<{ pid: number }>(
        'SELECT pg_backend_pid() AS pid',
      );
      const second = post(a.tokens.LT, `/bookings/${bookingId}/cancel`, {
        cancelledBy: 'guest',
      }).then((r) => r);
      await vi.waitFor(
        async () => {
          const { rows } = await pool.query(
            'SELECT 1 FROM pg_stat_activity WHERE $1 = ANY(pg_blocking_pids(pid))',
            [me[0].pid],
          );
          expect(rows).toHaveLength(1);
        },
        { timeout: 3_000, interval: 20 },
      );
      await client.query('COMMIT');
      expect((await second).status).toBe(200);
    } finally {
      await client.query('ROLLBACK');
      client.release();
    }
    expect(await cancelledBy(bookingId)).toBe('hotel');
    expect(await log()).toEqual([]);
  });

  it('nhận phòng trong lúc máy khác đang huỷ dở: chờ xong rồi báo đơn đã huỷ, không ghi gì', async () => {
    const { bookingId, stayId } = await booked(a, -5, 60, { channel: 'g2j' });
    const client = await pool.connect();
    let checkIn: Promise<request.Response>;
    try {
      await client.query('BEGIN');
      await client.query(
        `UPDATE bookings SET status = 'cancelled', cancelled_by = 'hotel' WHERE id = $1`,
        [bookingId],
      );
      const { rows: me } = await client.query<{ pid: number }>(
        'SELECT pg_backend_pid() AS pid',
      );
      checkIn = act(a, stayId, 'check-in', { roomId: a.rooms['102'] }).then(
        (r) => r,
      );
      await vi.waitFor(
        async () => {
          const { rows } = await pool.query(
            'SELECT 1 FROM pg_stat_activity WHERE $1 = ANY(pg_blocking_pids(pid))',
            [me[0].pid],
          );
          expect(rows).toHaveLength(1);
        },
        { timeout: 3_000, interval: 20 },
      );
      await client.query('COMMIT');
    } finally {
      await client.query('ROLLBACK');
      client.release();
    }
    const response = await checkIn;
    expect(response.status).toBe(409);
    expect(response.body).toMatchObject({
      message: 'Booking đã huỷ hoặc hết hạn giữ chỗ',
    });
    expect(await statusOf(stayId)).toBe('cancelled');
    expect(await actions()).not.toContain('booking.checked_in');
    await expectInventoryExact();
  });

  it('đơn app Khách và khách tại quầy thì không sửa được bên huỷ', async () => {
    for (const channel of ['direct', 'walk_in']) {
      const { bookingId } = await booked(a, 60, 120);
      await pool.query(
        `UPDATE bookings SET channel_code = $2, status = 'cancelled', cancelled_by = 'guest'
         WHERE id = $1`,
        [bookingId, channel],
      );
      await setBy(a.tokens.CHU, bookingId, 'hotel').expect(400);
      expect(await cancelledBy(bookingId)).toBe('guest');
    }
  });
});

describe('đánh dấu đơn không hoàn tiền', () => {
  const mark = (
    token: string,
    id: string,
    nonRefundable: unknown,
    more: object = {},
  ) =>
    request(app.getHttpServer())
      .put(`/bookings/${id}/non-refundable`)
      .set('Authorization', `Bearer ${token}`)
      .send({ nonRefundable, ...more });
  const detail = async (id: string) =>
    (await get(a.tokens.LT, `/bookings/${id}`)).body as BookingView;
  const settlement = async (id: string) =>
    (
      await pool.query<{ state: string }>(
        'SELECT state FROM booking_settlement WHERE booking_id = $1',
        [id],
      )
    ).rows[0].state;

  it('chủ, quản lý đánh dấu và bỏ được, có nhật ký, gửi lại không ghi thêm', async () => {
    const { bookingId } = await booked(a, 60, 120, { channel: 'g2j' });
    expect(await detail(bookingId)).toMatchObject({
      nonRefundable: false,
      confirmedAt: expect.any(String),
    });
    expect((await mark(a.tokens.QL, bookingId, true).expect(200)).body).toEqual(
      { bookingId, nonRefundable: true },
    );
    await mark(a.tokens.CHU, bookingId, true).expect(200);
    expect(await detail(bookingId)).toMatchObject({ nonRefundable: true });
    const listedOne = (
      await listed(a, { from: inMinutes(0), to: inMinutes(200) })
    ).find((x) => x.bookingId === bookingId);
    expect(listedOne).toMatchObject({ nonRefundable: true });
    await mark(a.tokens.CHU, bookingId, false).expect(200);
    expect(await detail(bookingId)).toMatchObject({ nonRefundable: false });
    const log = (await auditLog()).filter(
      (r) => r.action === 'booking.non_refundable_updated',
    );
    expect(log).toEqual([
      expect.objectContaining({
        actor_id: a.staff.QL,
        target_id: bookingId,
        details: { from: false, to: true, status: 'confirmed' },
      }),
      expect.objectContaining({
        actor_id: a.staff.CHU,
        details: { from: true, to: false, status: 'confirmed' },
      }),
    ]);
  });

  it('đơn đã huỷ đánh dấu được và đối soát tính công nợ', async () => {
    const { bookingId } = await booked(a, 60, 120, { channel: 'g2j' });
    await post(a.tokens.LT, `/bookings/${bookingId}/cancel`).expect(200);
    await mark(a.tokens.QL, bookingId, true).expect(200);
    // Chưa có giá thì đơn tính công nợ vẫn chờ người xem (không tự đoán).
    expect(await settlement(bookingId)).toBe('needs_review');
    await pool.query(
      `UPDATE bookings SET list_price_vnd = 200000, hotel_discount_vnd = 0,
         channel_discount_vnd = 0 WHERE id = $1`,
      [bookingId],
    );
    expect(await settlement(bookingId)).toBe('counted');
    expect((await auditLog()).at(-1)).toMatchObject({
      action: 'booking.non_refundable_updated',
      details: { from: false, to: true, status: 'cancelled' },
    });
  });

  it('lễ tân đánh dấu và bỏ được, có nhật ký', async () => {
    const { bookingId } = await booked(a, 60, 120, { channel: 'g2j' });
    await mark(a.tokens.LT, bookingId, true).expect(200);
    await mark(a.tokens.LT, bookingId, false).expect(200);
    const log = (await auditLog()).filter(
      (r) => r.action === 'booking.non_refundable_updated',
    );
    expect(log.map((r) => r.actor_id)).toEqual([a.staff.LT, a.staff.LT]);
  });

  it('kế toán 403; khách sạn khác 404; sai body 400', async () => {
    const { bookingId } = await booked(a, 60, 120, { channel: 'g2j' });
    await mark(a.tokens.KT, bookingId, true).expect(403);
    await mark(b.tokens.CHU, bookingId, true).expect(404);
    await mark(a.tokens.CHU, UNKNOWN, true).expect(404);
    await mark(a.tokens.CHU, bookingId, 'true').expect(400);
    await mark(a.tokens.CHU, bookingId, undefined).expect(400);
    expect(await detail(bookingId)).toMatchObject({ nonRefundable: false });
    expect(await actions()).not.toContain('booking.non_refundable_updated');
  });

  it('đơn đang giữ chỗ 409, khách tại quầy 400', async () => {
    const held = await hold(a, 60, 120, { channel: 'g2j' });
    await mark(a.tokens.CHU, held, true).expect(409);
    await post(a.tokens.LT, `/bookings/${held}/release-hold`).expect(200);
    // Huỷ khi còn giữ chỗ: chưa từng xác nhận, không có công nợ.
    expect(await detail(held)).toMatchObject({
      status: 'cancelled',
      confirmedAt: null,
    });
    await mark(a.tokens.CHU, held, true).expect(409);
    const walkIn = await post(a.tokens.LT, '/bookings/walk-in', {
      roomId: a.rooms['102'],
      stayType: 'hour',
      endsAt: inMinutes(120),
    }).expect(201);
    const walkInId = (walkIn.body as { bookingId: string }).bookingId;
    await mark(a.tokens.CHU, walkInId, true).expect(400);
    expect(await detail(walkInId)).toMatchObject({ nonRefundable: false });
    expect(await actions()).not.toContain('booking.non_refundable_updated');
  });

  describe('đơn thuộc kỳ đối soát đã qua', () => {
    // Đặt ngày ra của lượt; hôm nay theo múi giờ khách sạn (mặc định Việt Nam).
    const leaveOn = (stayId: string, day: string) =>
      pool.query(
        `UPDATE booking_rooms SET status = 'cancelled',
           starts_at = ($2::date + time '10:00') AT TIME ZONE 'Asia/Ho_Chi_Minh',
           ends_at = ($2::date + time '12:00') AT TIME ZONE 'Asia/Ho_Chi_Minh'
         WHERE id = $1`,
        [stayId, day],
      );
    const dayOf = async (sql: string) =>
      (
        await pool.query<{ day: string }>(
          `SELECT (${sql})::date::text AS day
           FROM (SELECT (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AS today) t`,
        )
      ).rows[0].day;
    async function cancelledOn(day: string) {
      const { bookingId, stayId } = await booked(a, 60, 120, {
        channel: 'g2j',
      });
      await post(a.tokens.LT, `/bookings/${bookingId}/cancel`).expect(200);
      await leaveOn(stayId, day);
      return bookingId;
    }

    it('cảnh báo 409, xác nhận rồi mới ghi, nhật ký có kỳ', async () => {
      const id = await cancelledOn('2026-01-15');
      const warned = await mark(a.tokens.LT, id, true).expect(409);
      expect(warned.body).toMatchObject({
        errorCode: 'settlement_period_ended',
        message: expect.stringContaining('01/01–15/01/2026'),
      });
      expect(await detail(id)).toMatchObject({ nonRefundable: false });
      expect(await actions()).not.toContain('booking.non_refundable_updated');

      await mark(a.tokens.LT, id, true, { confirmEndedPeriod: true }).expect(
        200,
      );
      expect((await auditLog()).at(-1)).toMatchObject({
        action: 'booking.non_refundable_updated',
        actor_id: a.staff.LT,
        details: {
          to: true,
          endedPeriodFrom: '2026-01-01',
          endedPeriodTo: '2026-01-15',
        },
      });
      // Bỏ dấu cũng đổi số đối soát nên cũng cảnh báo; không đổi gì thì không.
      await mark(a.tokens.CHU, id, true).expect(200);
      await mark(a.tokens.CHU, id, false).expect(409);
    });

    it('nửa sau tháng tính tới hết tháng, kể cả tháng 2', async () => {
      const id = await cancelledOn('2026-02-16');
      const warned = await mark(a.tokens.LT, id, true).expect(409);
      expect((warned.body as { message: string }).message).toContain(
        '16/02–28/02/2026',
      );
    });

    it('kênh đối soát theo tháng: kỳ là cả tháng', async () => {
      await pool.query(
        `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, settlement_cycle)
         VALUES ($1, 'g2j', '2026-03-01', 'monthly')`,
        [a.id],
      );
      try {
        const id = await cancelledOn('2026-03-10');
        const warned = await mark(a.tokens.LT, id, true).expect(409);
        expect((warned.body as { message: string }).message).toContain(
          '01/03–31/03/2026',
        );
      } finally {
        await pool.query('DELETE FROM channel_terms WHERE hotel_id = $1', [
          a.id,
        ]);
      }
    });

    it('ngày cuối của kỳ đang chạy thì chưa cảnh báo', async () => {
      const last = await dayOf(
        `CASE WHEN extract(day FROM today) <= 15
           THEN date_trunc('month', today) + interval '14 days'
           ELSE date_trunc('month', today) + interval '1 month - 1 day' END`,
      );
      await mark(a.tokens.LT, await cancelledOn(last), true).expect(200);
    });
  });
});

describe('danh sách booking', () => {
  it('lọc theo khoảng giờ, trạng thái và chia trang theo giờ vào', async () => {
    const late = await booked(a, 300, 360);
    const early = await booked(a, 60, 120);
    const held = await hold(a, 180, 240);
    const range = { from: inMinutes(0), to: inMinutes(400) };
    const ids = async (query: object) =>
      (await listed(a, query)).map((x) => x.bookingId);
    expect(await ids(range)).toEqual([early.bookingId, held, late.bookingId]);
    expect(await ids({ ...range, status: 'confirmed' })).toEqual([
      early.bookingId,
      late.bookingId,
    ]);
    expect(await ids({ from: inMinutes(130), to: inMinutes(290) })).toEqual([
      held,
    ]);
    const first = await ids({ ...range, limit: 2 });
    expect(first).toEqual([early.bookingId, held]);
    expect(await ids({ ...range, limit: 2, after: first[1] })).toEqual([
      late.bookingId,
    ]);
  });

  it('khách quá giờ chưa trả vẫn nằm trong danh sách của lúc này', async () => {
    const { bookingId } = await overdueIn(a, '102');
    const now = { from: inMinutes(-1), to: inMinutes(10) };
    expect(await listed(a, now)).toMatchObject([{ bookingId }]);
  });

  it('unsettled chỉ gồm lượt đã hết giờ mà chưa chốt', async () => {
    const overdue = await overdueIn(a, '102');
    const missed = await booked(a, -120, -60);
    await booked(a, -5, 60); // khách tới trễ nhưng còn trong giờ
    const query = { unsettled: true };
    const before = await listed(a, query);
    expect(before.map((x) => x.bookingId).toSorted()).toEqual(
      [overdue.bookingId, missed.bookingId].toSorted(),
    );
    await act(a, missed.stayId, 'no-show').expect(200);
    await act(a, overdue.stayId, 'check-out').expect(200);
    expect(await listed(a, query)).toEqual([]);
  });

  it('giữ chỗ quá hạn hiện là hết hạn', async () => {
    const id = await hold(a, 60, 120);
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [id],
    );
    const range = { from: inMinutes(0), to: inMinutes(400) };
    expect(await listed(a, range)).toMatchObject([{ status: 'expired' }]);
  });

  it('phòng ngừng hoạt động hiện là inactive', async () => {
    await pool.query(`UPDATE rooms SET is_active = false WHERE id = $1`, [
      a.rooms['101'],
    ]);
    expect(await roomView(a, '101')).toMatchObject({ state: 'inactive' });
    await pool.query(`UPDATE rooms SET is_active = true WHERE id = $1`, [
      a.rooms['101'],
    ]);
  });
});

describe('truy cập chéo khách sạn', () => {
  it('lượt ở và booking của khách sạn khác trả 404, không đổi gì', async () => {
    const { bookingId, stayId } = await checkedIn(a, '102');
    const before = await auditLog();
    for (const [action, body] of [
      ['assign', { roomId: b.rooms['102'] }],
      ['check-in', { roomId: b.rooms['102'] }],
      ['check-out', undefined],
      ['extend', { endsAt: inMinutes(300) }],
      ['no-show', undefined],
    ] as const) {
      await post(
        b.tokens.CHU,
        `/booking-rooms/${stayId}/${action}`,
        body,
      ).expect(404);
    }
    await get(b.tokens.CHU, `/bookings/${bookingId}`).expect(404);
    expect(await statusOf(stayId)).toBe('checked_in');
    expect(await auditLog()).toEqual(before);
  });

  it('danh sách chỉ có dữ liệu của khách sạn mình', async () => {
    const { bookingId } = await checkedIn(a, '102');
    const range = { from: inMinutes(-60), to: inMinutes(400) };
    expect(await listed(b, range)).toEqual([]);
    expect(await listed(b, { ...range, after: bookingId })).toEqual([]);
    const rooms = (await get(b.tokens.LT, '/rooms').expect(200))
      .body as RoomView[];
    expect(rooms.map((r) => r.roomId).toSorted()).toEqual(
      Object.values(b.rooms).toSorted(),
    );
    expect(rooms.every((r) => r.state === 'free')).toBe(true);
    await get(b.tokens.LT, '/bookings', { ...range, hotelId: a.id }).expect(
      400,
    );
  });

  it('phòng của khách sạn khác báo lỗi giống phòng không tồn tại, kể cả khi đang bận', async () => {
    await checkedIn(b, '102');
    const { stayId } = await booked(a, -5, 60);
    const errors = new Set<string>();
    for (const roomId of [b.rooms['102'], b.rooms['202'], UNKNOWN]) {
      for (const action of ['assign', 'check-in']) {
        errors.add((await act(a, stayId, action, { roomId }).expect(400)).text);
      }
      const response = await post(a.tokens.LT, '/bookings/walk-in', {
        roomId,
        stayType: 'hour',
        endsAt: inMinutes(60),
      }).expect(400);
      errors.add(response.text);
    }
    expect(errors.size).toBe(1);
  });
});

describe('dữ liệu nhập sai', () => {
  it('từ chối với 400', async () => {
    const { stayId } = await checkedIn(a, '102');
    const bodies: [string, object][] = [
      ['assign', {}],
      ['assign', { roomId: 'khong-phai-uuid' }],
      ['check-in', { roomId: a.rooms['102'], hotelId: b.id }],
      ['extend', {}],
      ['extend', { endsAt: '2027-01-10T14:00:00' }],
      ['extend', { endsAt: '2127-01-10T14:00:00+07:00' }],
      ['extend', { hours: 1 }],
    ];
    for (const [action, body] of bodies) {
      const response = await act(a, stayId, action, body);
      expect(response.status, `${action} ${JSON.stringify(body)}`).toBe(400);
    }
    const queries: object[] = [
      {},
      { from: inMinutes(0) },
      { from: inMinutes(10), to: inMinutes(0) },
      { from: inMinutes(0), to: '2127-01-10T14:00:00+07:00' },
      { unsettled: 'yes' },
      { unsettled: true, limit: 201 },
      { unsettled: true, status: 'checked_in' },
      { unsettled: true, guestNickname: NICKNAME },
    ];
    for (const query of queries) {
      const response = await get(a.tokens.LT, '/bookings', query);
      expect(response.status, JSON.stringify(query)).toBe(400);
    }
  });
});
