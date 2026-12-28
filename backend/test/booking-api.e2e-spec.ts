import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AuditService } from '../src/audit/audit.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';
import { futureDate } from './support/future-date.js';

const PASSWORD = 'mat-khau-dung-1';
const NICKNAME = 'Gau Truc';
const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';

interface Hotel {
  id: string;
  /** Mã nhân viên -> id. */
  staff: Record<string, string>;
  tokens: Record<string, string>;
  standard: string;
  rooms: Record<string, string>;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let a: Hotel;
let b: Hotel;

const DATE = futureDate();
const at = (time: string) => `${DATE}T${time}:00+07:00`;
const minutesFromNow = (minutes: number) =>
  new Date(Date.now() + minutes * 60_000).toISOString();

const stay = (hotel: Hotel, from = at('14:00'), to = at('16:00')) => ({
  roomTypeId: hotel.standard,
  stayType: 'hour',
  startsAt: from,
  endsAt: to,
});
const order = (hotel: Hotel, from?: string, to?: string) => ({
  channelCode: 'zalo',
  guestNickname: NICKNAME,
  rooms: [stay(hotel, from, to)],
});

const post = (token: string, path: string, body: object = {}) =>
  request(app.getHttpServer())
    .post(path)
    .set('Authorization', `Bearer ${token}`)
    .send(body);
const availability = (token: string, query: object) =>
  request(app.getHttpServer())
    .get('/bookings/availability')
    .query(query)
    .set('Authorization', `Bearer ${token}`);

const inventory = (token: string, query: object) =>
  request(app.getHttpServer())
    .get('/bookings/inventory')
    .query(query)
    .set('Authorization', `Bearer ${token}`);

async function hold(hotel: Hotel, from?: string, to?: string) {
  const response = await post(
    hotel.tokens.LT,
    '/bookings',
    order(hotel, from, to),
  ).expect(201);
  return (response.body as { bookingId: string }).bookingId;
}

/** Nhật ký booking, cũ trước. */
async function auditLog() {
  const { rows } = await pool.query<{
    hotel_id: string;
    actor_id: string;
    action: string;
    target_type: string;
    target_id: string;
    details: object;
  }>(
    `SELECT hotel_id, actor_id, action, target_type, target_id, details
     FROM audit_log WHERE action LIKE 'booking.%' ORDER BY id`,
  );
  return rows;
}
const count = async (table: 'bookings' | 'booking_rooms') =>
  (await pool.query(`SELECT 1 FROM ${table}`)).rowCount;

/** Chưa có API nhận phòng: đưa khách vào phòng thẳng trong database. */
async function checkedIn(hotel: Hotel, roomCode: string) {
  const bookingId = await hold(hotel, minutesFromNow(-30), minutesFromNow(90));
  await post(hotel.tokens.LT, `/bookings/${bookingId}/confirm`).expect(200);
  const { rows } = await pool.query<{ id: string }>(
    `UPDATE booking_rooms SET room_id = $2, status = 'checked_in', checked_in_at = now()
     WHERE booking_id = $1 RETURNING id`,
    [bookingId, hotel.rooms[roomCode]],
  );
  return { bookingId, bookingRoomId: rows[0].id };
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
  const types = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard') RETURNING id`,
    [id],
  );
  const rooms = await pool.query<{ id: string; code: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     VALUES ($1, $2, '102'), ($1, $2, '202') RETURNING id, code`,
    [id, types.rows[0].id],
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
    standard: types.rows[0].id,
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

// Giữ nguyên khách sạn và phiên đăng nhập, chỉ dọn booking và nhật ký.
beforeEach(async () => {
  await pool.query(`
    ALTER TABLE audit_log DISABLE TRIGGER audit_log_append_only;
    TRUNCATE bookings, room_availability, room_block_usage, audit_log CASCADE;
    ALTER TABLE audit_log ENABLE TRIGGER audit_log_append_only;`);
});

afterEach(() => {
  vi.restoreAllMocks();
});

describe('phân quyền', () => {
  const calls: [string, (token: string) => request.Test][] = [
    [
      'tra phòng',
      (t) => availability(t, { startsAt: at('14:00'), endsAt: at('16:00') }),
    ],
    [
      'lưới tồn phòng',
      (t) => inventory(t, { startsAt: at('14:00'), endsAt: at('16:00') }),
    ],
    ['giữ chỗ', (t) => post(t, '/bookings', order(a))],
    ['xác nhận', (t) => post(t, `/bookings/${UNKNOWN}/confirm`)],
    ['huỷ', (t) => post(t, `/bookings/${UNKNOWN}/cancel`)],
    ['bỏ giữ chỗ', (t) => post(t, `/bookings/${UNKNOWN}/release-hold`)],
    [
      'chuyển phòng',
      (t) =>
        post(t, `/booking-rooms/${UNKNOWN}/move`, { roomId: a.rooms['202'] }),
    ],
  ];

  it.each(calls)(
    '%s: kế toán bị chặn, chưa đăng nhập bị chặn',
    async (_, call) => {
      await call(a.tokens.KT).expect(403);
      await call('khong-co-phien').expect(401);
      expect(await count('bookings')).toBe(0);
      expect(await auditLog()).toEqual([]);
    },
  );

  it.each(['CHU', 'QL', 'LT'])('%s giữ chỗ được', async (code) => {
    await post(a.tokens[code], '/bookings', order(a)).expect(201);
  });
});

describe('giữ chỗ, xác nhận, huỷ', () => {
  it('đi hết một lượt, số phòng trống đổi theo và nhật ký ghi đúng người', async () => {
    const period = { startsAt: at('14:00'), endsAt: at('16:00') };
    const free = async () =>
      (await availability(a.tokens.LT, period).expect(200)).body as object[];
    expect(await free()).toEqual([
      {
        roomTypeId: a.standard,
        code: 'STANDARD',
        name: 'Standard',
        available: 2,
      },
    ]);

    const held = await post(a.tokens.LT, '/bookings', order(a)).expect(201);
    const { bookingId, holdExpiresAt } = held.body as {
      bookingId: string;
      holdExpiresAt: string;
    };
    expect(Date.parse(holdExpiresAt)).toBeGreaterThan(Date.now());
    expect(await free()).toMatchObject([{ available: 1 }]);

    const confirmed = await post(
      a.tokens.QL,
      `/bookings/${bookingId}/confirm`,
    ).expect(200);
    expect(confirmed.body).toEqual({ bookingId, status: 'confirmed' });
    const cancelled = await post(
      a.tokens.CHU,
      `/bookings/${bookingId}/cancel`,
    ).expect(200);
    expect(cancelled.body).toEqual({ bookingId, status: 'cancelled' });
    expect(await free()).toMatchObject([{ available: 2 }]);

    const target = {
      hotel_id: a.id,
      target_type: 'booking',
      target_id: bookingId,
    };
    const log = await auditLog();
    expect(log).toEqual([
      {
        ...target,
        actor_id: a.staff.LT,
        action: 'booking.held',
        details: { channel: 'zalo', rooms: 1 },
      },
      {
        ...target,
        actor_id: a.staff.QL,
        action: 'booking.confirmed',
        details: {},
      },
      {
        ...target,
        actor_id: a.staff.CHU,
        action: 'booking.cancelled',
        details: { fromStatus: 'confirmed' },
      },
    ]);
    expect(JSON.stringify(log)).not.toContain(NICKNAME);
  });

  it('bấm lại thì vẫn thành công nhưng không ghi thêm nhật ký', async () => {
    const id = await hold(a);
    for (const action of ['confirm', 'confirm', 'cancel', 'cancel']) {
      await post(a.tokens.LT, `/bookings/${id}/${action}`).expect(200);
    }
    expect((await auditLog()).map((r) => r.action)).toEqual([
      'booking.held',
      'booking.confirmed',
      'booking.cancelled',
    ]);
  });

  it('bỏ giữ chỗ chỉ huỷ đơn đang giữ; đơn đã xác nhận giữ nguyên, không ghi nhật ký', async () => {
    const held = await hold(a);
    const confirmed = await hold(a);
    await post(a.tokens.LT, `/bookings/${confirmed}/confirm`).expect(200);

    const release = (id: string) =>
      post(a.tokens.LT, `/bookings/${id}/release-hold`).expect(200);
    expect((await release(held)).body).toEqual({
      bookingId: held,
      status: 'cancelled',
    });
    expect((await release(held)).body).toMatchObject({ status: 'cancelled' });
    expect((await release(confirmed)).body).toEqual({
      bookingId: confirmed,
      status: 'confirmed',
    });
    // Giữ chỗ đã quá hạn mà chưa nhả thì vẫn bỏ được, nhả phòng ngay.
    const overdue = await hold(a);
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [overdue],
    );
    await release(overdue);

    const { rows } = await pool.query<{ id: string; status: string }>(
      'SELECT id, status FROM bookings',
    );
    expect(Object.fromEntries(rows.map((r) => [r.id, r.status]))).toEqual({
      [held]: 'cancelled',
      [confirmed]: 'confirmed',
      [overdue]: 'cancelled',
    });
    const log = (await auditLog()).filter(
      (r) => r.action === 'booking.cancelled',
    );
    expect(log.map((r) => [r.target_id, r.details])).toEqual([
      [held, { fromStatus: 'held' }],
      [overdue, { fromStatus: 'held' }],
    ]);
  });

  it('hết phòng thì 409, không để lại booking hay nhật ký', async () => {
    await hold(a);
    await hold(a);
    await post(a.tokens.LT, '/bookings', order(a)).expect(409);
    expect(await count('bookings')).toBe(2);
    expect(await auditLog()).toHaveLength(2);
  });

  it('nhiều người cùng giành 2 phòng thì đúng 2 đơn và 2 dòng nhật ký', async () => {
    const responses = await Promise.all(
      Array.from({ length: 12 }, () =>
        post(a.tokens.LT, '/bookings', order(a)),
      ),
    );
    const statuses = responses.map((r) => r.status);
    expect(statuses.filter((s) => s === 201)).toHaveLength(2);
    expect(statuses.filter((s) => s === 409)).toHaveLength(10);
    expect(await auditLog()).toHaveLength(2);
  });

  it('quá 10 phút thì không xác nhận được nữa', async () => {
    const id = await hold(a);
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
      [id],
    );
    await post(a.tokens.LT, `/bookings/${id}/confirm`).expect(409);
    expect(await auditLog()).toHaveLength(1);
  });

  it('không ghi được nhật ký thì thao tác cũng không được lưu', async () => {
    const id = await hold(a);
    vi.spyOn(
      app.get(AuditService, { strict: false }),
      'record',
    ).mockRejectedValue(new Error('nhat ky hong'));
    await post(a.tokens.LT, '/bookings', order(a)).expect(500);
    await post(a.tokens.LT, `/bookings/${id}/confirm`).expect(500);
    await post(a.tokens.LT, `/bookings/${id}/cancel`).expect(500);
    const { rows } = await pool.query('SELECT id, status FROM bookings');
    expect(rows).toEqual([{ id, status: 'held' }]);
  });
});

describe('chuyển phòng', () => {
  it('chuyển được khách đang ở, nhật ký ghi phòng cũ và phòng mới', async () => {
    const { bookingId, bookingRoomId } = await checkedIn(a, '102');
    const response = await post(
      a.tokens.QL,
      `/booking-rooms/${bookingRoomId}/move`,
      { roomId: a.rooms['202'] },
    ).expect(200);
    const moved = (response.body as { bookingRoomId: string }).bookingRoomId;
    expect((await auditLog()).at(-1)).toEqual({
      hotel_id: a.id,
      actor_id: a.staff.QL,
      action: 'booking.guest_moved',
      target_type: 'booking',
      target_id: bookingId,
      details: {
        fromBookingRoomId: bookingRoomId,
        toBookingRoomId: moved,
        fromRoomId: a.rooms['102'],
        toRoomId: a.rooms['202'],
      },
    });
  });

  it('phòng mới đang có khách thì 409 và không ghi nhật ký', async () => {
    const { bookingRoomId } = await checkedIn(a, '102');
    await checkedIn(a, '202');
    await post(a.tokens.LT, `/booking-rooms/${bookingRoomId}/move`, {
      roomId: a.rooms['202'],
    }).expect(409);
    expect((await auditLog()).map((r) => r.action)).not.toContain(
      'booking.guest_moved',
    );
  });
});

describe('truy cập chéo khách sạn', () => {
  it('booking và lượt ở của khách sạn khác coi như không có', async () => {
    const id = await hold(a);
    const { bookingRoomId } = await checkedIn(a, '102');
    const before = await auditLog();
    await post(b.tokens.CHU, `/bookings/${id}/confirm`).expect(404);
    await post(b.tokens.CHU, `/bookings/${id}/cancel`).expect(404);
    await post(b.tokens.CHU, `/bookings/${id}/release-hold`).expect(404);
    await post(b.tokens.CHU, `/booking-rooms/${bookingRoomId}/move`, {
      roomId: b.rooms['202'],
    }).expect(404);
    expect(await auditLog()).toEqual(before);
    const { rows } = await pool.query(
      'SELECT status FROM bookings WHERE id = $1',
      [id],
    );
    expect(rows).toEqual([{ status: 'held' }]);
  });

  it('không dùng được hạng phòng hay phòng của khách sạn khác, lỗi giống id không tồn tại', async () => {
    const foreign = await post(a.tokens.LT, '/bookings', order(b)).expect(400);
    const unknown = await post(a.tokens.LT, '/bookings', {
      ...order(a),
      rooms: [{ ...stay(a), roomTypeId: UNKNOWN }],
    }).expect(400);
    expect(foreign.body).toEqual(unknown.body);

    const { bookingRoomId } = await checkedIn(a, '102');
    const move = (roomId: string) =>
      post(a.tokens.LT, `/booking-rooms/${bookingRoomId}/move`, {
        roomId,
      }).expect(400);
    expect((await move(b.rooms['202'])).body).toEqual(
      (await move(UNKNOWN)).body,
    );
    // Khách vẫn ở phòng cũ.
    const { rows } = await pool.query(
      'SELECT room_id, status FROM booking_rooms WHERE id = $1',
      [bookingRoomId],
    );
    expect(rows).toEqual([{ room_id: a.rooms['102'], status: 'checked_in' }]);
  });

  it('tra phòng chỉ thấy hạng phòng của khách sạn mình', async () => {
    const period = { startsAt: at('14:00'), endsAt: at('16:00') };
    const response = await availability(b.tokens.LT, period).expect(200);
    expect(response.body).toMatchObject([{ roomTypeId: b.standard }]);
    await availability(b.tokens.LT, { ...period, hotelId: a.id }).expect(400);
  });
});

describe('dữ liệu nhập sai', () => {
  it('từ chối với 400 và không lưu gì', async () => {
    const valid = order(a);
    const withRoom = (change: object) => ({
      ...valid,
      rooms: [{ ...stay(a), ...change }],
    });
    const bodies: [string, object][] = [
      ['gửi kèm hotelId', { ...valid, hotelId: b.id }],
      ['trường lạ trong phòng', withRoom({ priceVnd: 1 })],
      ['không có phòng', { ...valid, rooms: [] }],
      [
        'quá nhiều phòng',
        { ...valid, rooms: Array.from({ length: 21 }, () => stay(a)) },
      ],
      ['loại lưu trú lạ', withRoom({ stayType: 'week' })],
      ['giờ thiếu múi giờ', withRoom({ startsAt: `${DATE}T14:00:00` })],
      ['giờ ra trước giờ vào', withRoom({ endsAt: at('13:00') })],
      ['gõ nhầm năm', withRoom({ endsAt: '2127-01-10T16:00:00+07:00' })],
      ['kênh không có', { ...valid, channelCode: 'khong_co' }],
      ['ký tự điều khiển', { ...valid, guestNickname: 'Gau\u0000' }],
    ];
    for (const [name, body] of bodies) {
      const response = await post(a.tokens.LT, '/bookings', body);
      expect(response.status, name).toBe(400);
    }
    await post(a.tokens.LT, '/bookings/khong-phai-uuid/confirm').expect(400);
    for (const [startsAt, endsAt] of [
      [`${DATE}T14:00:00`, at('16:00')],
      ['hom nay', 'ngay mai'],
      [at('16:00'), at('14:00')],
      [at('14:00'), '2127-01-10T16:00:00+07:00'],
    ]) {
      await availability(a.tokens.LT, { startsAt, endsAt }).expect(400);
    }
    await availability(a.tokens.LT, {}).expect(400);
    expect(await count('bookings')).toBe(0);
    expect(await auditLog()).toEqual([]);
  });

  it('số điện thoại trong biệt danh bị từ chối, không lặp lại trong lỗi và log', async () => {
    const printed: unknown[] = [];
    for (const method of ['log', 'warn', 'error'] as const) {
      vi.spyOn(console, method).mockImplementation((...args) => {
        printed.push(...args);
      });
    }
    for (const stream of [process.stdout, process.stderr]) {
      vi.spyOn(stream, 'write').mockImplementation((chunk) => {
        printed.push(String(chunk));
        return true;
      });
    }
    const response = await post(a.tokens.LT, '/bookings', {
      ...order(a),
      guestNickname: 'Khach 0900 000 000',
    });
    vi.restoreAllMocks();
    expect(response.status).toBe(400);
    expect(response.text).not.toContain('0900');
    expect(printed.map(String).join('\n')).not.toContain('0900');
    expect(await count('bookings')).toBe(0);
  });
});

describe('lưới tồn phòng', () => {
  it('mỗi block 30 phút có đủ số đếm, khớp với giữ chỗ vừa tạo', async () => {
    await post(a.tokens.LT, '/bookings', order(a)).expect(201);
    const rows = (
      await inventory(a.tokens.LT, {
        startsAt: at('14:00'),
        endsAt: at('16:00'),
      }).expect(200)
    ).body as {
      roomTypeId: string;
      blockStart: string;
      total: number;
      held: number;
      sellable: number;
    }[];
    expect(rows).toHaveLength(4);
    for (const row of rows) {
      expect(row.roomTypeId).toBe(a.standard);
      expect(row.held).toBe(1);
      expect(row.total - row.held).toBe(row.sellable);
    }
  });

  it('khoảng quá 7 ngày bị từ chối', async () => {
    await inventory(a.tokens.LT, {
      startsAt: at('14:00'),
      endsAt: new Date(Date.parse(at('14:00')) + 8 * 86_400_000).toISOString(),
    }).expect(400);
  });
});
