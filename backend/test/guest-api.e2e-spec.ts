import { createHash, randomBytes } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { BookingService } from '../src/booking/booking.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const NICKNAME = 'Gau Truc';
const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';

interface Hotel {
  id: string;
  standard: string;
  deluxe: string;
  rooms: string[];
}
interface Hold {
  holdId: string;
  expiresAt: string;
  serverTime: string;
  priceVnd: number | null;
}
interface Order {
  id: string;
  checkinCode: string;
  status: string;
  nickname: string;
  priceVnd: number | null;
  startsAt: string;
  endsAt: string;
  stayStatus: string;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotel: Hotel;

let calls = 0;
const newIp = () => `10.0.${Math.floor(++calls / 250)}.${calls % 250}`;
const newDevice = () => randomBytes(32).toString('base64url');

const HALF_HOUR = 30 * 60_000;
// Bước 30 phút đầu tiên cách bây giờ ít nhất 1 giờ.
const firstStart = Math.ceil(Date.now() / HALF_HOUR + 2) * HALF_HOUR;
const time = (halfHours: number) =>
  new Date(firstStart + halfHours * HALF_HOUR).toISOString();

const body = (change: object = {}) => ({
  hotelId: hotel.id,
  roomTypeId: hotel.standard,
  stayType: 'hour',
  startsAt: time(0),
  endsAt: time(4),
  ...change,
});

const send = (
  method: 'get' | 'post' | 'delete',
  path: string,
  device?: string,
  payload?: object,
  ip = newIp(),
) => {
  const call = request(app.getHttpServer())[method](path);
  call.set('x-forwarded-for', ip);
  if (device !== undefined) call.set('x-device-key', device);
  return payload ? call.send(payload) : call;
};
const holdCall = (device: string, change?: object) =>
  send('post', '/public/holds', device, body(change));
const hold = async (device: string, change?: object) =>
  ((await holdCall(device, change).expect(201)).body as Hold).holdId;
const confirm = (device: string, id: string, nickname = NICKNAME) =>
  send('post', `/public/holds/${id}/confirm`, device, { nickname });
const cancel = (device: string, id: string) =>
  send('post', `/public/bookings/${id}/cancel`, device);
const release = (device: string, id: string) =>
  send('delete', `/public/holds/${id}`, device);
const orders = async (device: string) =>
  (await send('get', '/public/bookings', device).expect(200)).body as Order[];
const code = (response: request.Response) =>
  (response.body as { errorCode?: string }).errorCode;

async function rows<T extends pg.QueryResultRow>(sql: string) {
  return (await pool.query<T>(sql)).rows;
}
const statuses = async () =>
  (
    await rows<{ status: string }>(
      'SELECT status FROM bookings ORDER BY created_at',
    )
  ).map((r) => r.status);
/** Số phòng đang bị giữ hoặc đã bán ở block đầu tiên. */
const taken = async () =>
  (
    await pool.query<{ n: number }>(
      `SELECT COALESCE(sum(held + booked), 0)::int AS n
       FROM room_availability WHERE block_start = $1`,
      [time(0)],
    )
  ).rows[0].n;
const expire = (id: string) =>
  pool.query(
    `UPDATE bookings SET hold_expires_at = now() - interval '1 second' WHERE id = $1`,
    [id],
  );

/** Khách sạn nhận đặt trên app: có khu vực, có mã, có phòng và có người nhận đơn. */
async function addHotel(): Promise<Hotel> {
  const [{ id }] = await rows<{ id: string }>(
    `WITH area AS (INSERT INTO areas (name) VALUES ('Quận 1') RETURNING id)
     INSERT INTO hotels (name, code, area_id) SELECT 'KSA', 'KSA', id FROM area
     RETURNING id`,
  );
  await pool.query(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash)
     VALUES ($1, 'CHU', 'Chu', 'owner', 'khong-dung')`,
    [id],
  );
  const types = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name)
     VALUES ($1, 'STANDARD', 'Standard'), ($1, 'DELUXE', 'Deluxe') RETURNING id`,
    [id],
  );
  const [standard, deluxe] = types.rows.map((r) => r.id);
  const rooms = await pool.query<{ id: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     VALUES ($1, $2, '102'), ($1, $2, '202'), ($1, $3, '101') RETURNING id`,
    [id, standard, deluxe],
  );
  return { id, standard, deluxe, rooms: rooms.rows.map((r) => r.id) };
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  // Đặt rõ ngưỡng chặn không đến, không dựa vào mặc định (đọc lúc tạo app).
  process.env.GUEST_NO_SHOW_LIMIT = '2';
  process.env.GUEST_NO_SHOW_DAYS = '90';
  process.env.GUEST_MAX_UPCOMING_BOOKINGS = '3';
  // Cọc/OTP tắt: máy bị chặn nhận 403 như cũ dù gửi header xác thực.
  process.env.GUEST_VERIFICATION_MODE = 'off';
  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] }).compile()
  ).createNestApplication<INestApplication<App>>();
  // Giới hạn tần suất tính theo IP: mỗi lần gọi giả một IP, trừ test về giới hạn.
  app.getHttpAdapter().getInstance().set('trust proxy', true);
  await app.init();
  hotel = await addHotel();
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
  delete process.env.GUEST_NO_SHOW_LIMIT;
  delete process.env.GUEST_NO_SHOW_DAYS;
  delete process.env.GUEST_MAX_UPCOMING_BOOKINGS;
  delete process.env.GUEST_VERIFICATION_MODE;
});

beforeEach(async () => {
  await pool.query(`
    ALTER TABLE audit_log DISABLE TRIGGER audit_log_append_only;
    TRUNCATE bookings, room_availability, room_block_usage, audit_log CASCADE;
    ALTER TABLE audit_log ENABLE TRIGGER audit_log_append_only;`);
});

afterEach(() => {
  vi.restoreAllMocks();
});

describe('mã máy', () => {
  const calls: [string, (device?: string) => request.Test][] = [
    ['giữ chỗ', (d) => send('post', '/public/holds', d, body())],
    ['nhả', (d) => send('delete', `/public/holds/${UNKNOWN}`, d)],
    [
      'xác nhận',
      (d) =>
        send('post', `/public/holds/${UNKNOWN}/confirm`, d, {
          nickname: NICKNAME,
        }),
    ],
    ['danh sách', (d) => send('get', '/public/bookings', d)],
    ['huỷ', (d) => send('post', `/public/bookings/${UNKNOWN}/cancel`, d)],
  ];

  it.each(calls)('%s: thiếu hoặc sai dạng thì 401', async (_, call) => {
    for (const device of [undefined, 'ngan', `${newDevice()}=`]) {
      expect(code(await call(device).expect(401))).toBe('device_key_required');
    }
    expect(await statuses()).toEqual([]);
  });

  it('đơn của máy khác coi như không có', async () => {
    const owner = newDevice();
    const other = newDevice();
    const id = await hold(owner);
    await release(other, id).expect(404);
    await confirm(other, id).expect(404);
    await confirm(owner, id).expect(200);
    await cancel(other, id).expect(404);
    await confirm(other, id).expect(404);
    expect(await orders(other)).toEqual([]);
    expect(await statuses()).toEqual(['confirmed']);
  });

  it('chỉ lưu bản băm, không có mã gốc trong database, log hay câu trả lời', async () => {
    const printed: unknown[] = [];
    for (const stream of [process.stdout, process.stderr]) {
      vi.spyOn(stream, 'write').mockImplementation((chunk) => {
        printed.push(String(chunk));
        return true;
      });
    }
    const device = newDevice();
    const id = await hold(device);
    const confirmed = await confirm(device, id).expect(200);
    const listed = await send('get', '/public/bookings', device).expect(200);
    vi.restoreAllMocks();
    const stored = JSON.stringify([
      await rows('SELECT * FROM bookings'),
      await rows('SELECT * FROM audit_log'),
      await rows('SELECT * FROM outbox_events'),
    ]);
    for (const text of [
      stored,
      confirmed.text,
      listed.text,
      printed.join('\n'),
    ]) {
      expect(text).not.toContain(device);
    }
    const [{ length }] = await rows<{ length: number }>(
      'SELECT octet_length(device_hash) AS length FROM bookings',
    );
    expect(length).toBe(32);
  });
});

describe('giữ chỗ', () => {
  it('giữ 10 phút bằng kênh direct, nhật ký không có người thao tác', async () => {
    const response = await holdCall(newDevice()).expect(201);
    const held = response.body as Hold;
    expect(response.headers['cache-control']).toBe('no-store');
    expect(held.priceVnd).toBeNull();
    const minutes =
      (Date.parse(held.expiresAt) - Date.parse(held.serverTime)) / 60_000;
    expect(minutes).toBeGreaterThan(9.9);
    expect(minutes).toBeLessThanOrEqual(10);
    expect(await rows('SELECT channel_code, status FROM bookings')).toEqual([
      { channel_code: 'direct', status: 'held' },
    ]);
    expect(
      await rows('SELECT actor_id, action, details FROM audit_log'),
    ).toEqual([
      {
        actor_id: null,
        action: 'booking.held',
        details: { by: 'guest', channel: 'direct', rooms: 1 },
      },
    ]);
  });

  it('nhiều máy giành 2 phòng thì đúng 2 máy được', async () => {
    const responses = await Promise.all(
      Array.from({ length: 12 }, () => holdCall(newDevice())),
    );
    expect(responses.filter((r) => r.status === 201)).toHaveLength(2);
    const lost = responses.filter((r) => r.status === 409);
    expect(lost).toHaveLength(10);
    expect(lost.map(code)).toEqual(Array(10).fill('sold_out'));
    expect(await taken()).toBe(2);
    expect(await statuses()).toHaveLength(2);
  });

  it('một máy gửi lại cùng lúc nhiều lần vẫn chỉ giữ một chỗ', async () => {
    const device = newDevice();
    const ids = await Promise.all(
      Array.from({ length: 6 }, () => hold(device)),
    );
    expect(new Set(ids).size).toBe(1);
    expect(await taken()).toBe(1);
  });

  it('giữ chỗ khác thì chỗ cũ được nhả; chỗ mới thất bại thì chỗ cũ còn nguyên', async () => {
    const device = newDevice();
    const other = newDevice();
    await hold(other, { roomTypeId: hotel.deluxe });
    const first = await hold(device);
    expect(
      code(await holdCall(device, { roomTypeId: hotel.deluxe }).expect(409)),
    ).toBe('sold_out');
    expect(await taken()).toBe(2);
    expect(await statuses()).toEqual(['held', 'held']);

    const second = await hold(device, { endsAt: time(6) });
    expect(second).not.toBe(first);
    expect(await statuses()).toEqual(['held', 'expired', 'held']);
    expect(await taken()).toBe(2);
    expect(await orders(device)).toEqual([]);
  });

  it('chỗ hết hạn được nhả cho người sau', async () => {
    const id = await hold(newDevice(), { roomTypeId: hotel.deluxe });
    await expire(id);
    await hold(newDevice(), { roomTypeId: hotel.deluxe });
    expect(await statuses()).toEqual(['expired', 'held']);
  });

  it('dữ liệu sai thì 400 và không lưu gì', async () => {
    const device = newDevice();
    const window = (change: object) => holdCall(device, change).expect(400);
    for (const change of [
      { startsAt: time(-6), endsAt: time(-2) },
      { endsAt: time(40) },
      { startsAt: time(480), endsAt: time(484) },
      { stayType: 'night' },
    ]) {
      expect(code(await window(change))).toBe('invalid_window');
    }
    for (const change of [
      { channelCode: 'zalo' },
      { guestNickname: 'x' },
      { priceVnd: 1 },
      { startsAt: '2027-01-10T14:00:00' },
      { roomTypeId: UNKNOWN },
    ]) {
      await window(change);
    }
    expect(await statuses()).toEqual([]);
  });

  it('quá 20 lần một phút từ một IP thì 429', async () => {
    const device = newDevice();
    const from = (ip: string, who: string) =>
      send('post', '/public/holds', who, body(), ip);
    for (let i = 0; i < 20; i += 1) {
      await from('192.0.2.1', device).expect(201);
    }
    await from('192.0.2.1', newDevice()).expect(429);
    await from('192.0.2.2', newDevice()).expect(201);
  });
});

describe('giới hạn tần suất của nhả, xác nhận, huỷ, danh sách', () => {
  const bookings = '/public/bookings';
  const routes: [
    string,
    'get' | 'post' | 'delete',
    string,
    number,
    number,
    object?,
  ][] = [
    ['nhả', 'delete', `/public/holds/${UNKNOWN}`, 120, 404],
    [
      'xác nhận',
      'post',
      `/public/holds/${UNKNOWN}/confirm`,
      120,
      404,
      { nickname: NICKNAME },
    ],
    ['huỷ', 'post', `${bookings}/${UNKNOWN}/cancel`, 120, 404],
    ['danh sách', 'get', bookings, 300, 200],
  ];

  it.each(routes)(
    '%s: quá mức từ một IP thì 429, IP khác không sao',
    async (_, method, path, limit, normal, payload) => {
      const ip = newIp();
      const from = (address: string, device = newDevice()) =>
        send(method, path, device, payload, address);
      // Sai mã máy cũng bị đếm: giới hạn chạy trước khi đọc mã.
      await from(ip, 'sai').expect(401);
      for (let i = 1; i < limit; i += 1) await from(ip).expect(normal);
      await from(ip).expect(429);
      await from(ip, 'sai').expect(429);
      await from(newIp()).expect(normal);
    },
    30_000,
  );

  it('đếm riêng từng route: hết lượt giữ chỗ vẫn xác nhận, xem, huỷ được', async () => {
    const ip = newIp();
    const device = newDevice();
    const id = await hold(device);
    for (let i = 0; i < 20; i += 1) {
      await send('post', '/public/holds', 'sai', body(), ip).expect(401);
    }
    await send('post', '/public/holds', device, body(), ip).expect(429);
    await send(
      'post',
      `/public/holds/${id}/confirm`,
      device,
      { nickname: NICKNAME },
      ip,
    ).expect(200);
    await send('get', bookings, device, undefined, ip).expect(200);
    await send(
      'post',
      `${bookings}/${id}/cancel`,
      device,
      undefined,
      ip,
    ).expect(200);
  });

  it('IPv6 đếm chung theo /64', async () => {
    const path = `/public/holds/${UNKNOWN}`;
    const from = (ip: string) => send('delete', path, 'sai', undefined, ip);
    for (let i = 1; i <= 120; i += 1) {
      await from(`2001:db8:1:1::${i.toString(16)}`).expect(401);
    }
    await from('2001:db8:1:1:ffff::1').expect(429);
    await from('2001:db8:1:2::1').expect(401);
  });
});

describe('nhả, xác nhận, huỷ, danh sách', () => {
  it('nhả thì phòng trống lại, gọi lại được, không thành đơn đã huỷ', async () => {
    const device = newDevice();
    const id = await hold(device);
    await release(device, id).expect(204);
    await release(device, id).expect(204);
    expect(await taken()).toBe(0);
    expect(await orders(device)).toEqual([]);
    expect(code(await confirm(device, id).expect(409))).toBe('hold_expired');
    expect(code(await cancel(device, id).expect(409))).toBe('not_cancellable');
  });

  it('xác nhận, xem, huỷ; gọi lại vẫn một đơn và giữ biệt danh đầu', async () => {
    const device = newDevice();
    const id = await hold(device);
    const first = await confirm(device, id).expect(200);
    const order = first.body as Order;
    expect(order).toEqual({
      id,
      code: expect.stringMatching(/^[A-HJKMNP-Z2-9]{6}$/),
      checkinCode: expect.stringMatching(/^[0-9]{6}$/),
      hotelId: hotel.id,
      hotelName: 'KSA',
      areaName: 'Quận 1',
      hotelAddress: null,
      hotelLat: null,
      hotelLng: null,
      hotelPhone: null,
      roomTypeId: hotel.standard,
      roomTypeName: 'Standard',
      stayType: 'hour',
      startsAt: time(0),
      endsAt: time(4),
      priceVnd: null,
      nickname: NICKNAME,
      status: 'confirmed',
      stayStatus: 'reserved',
    });
    const again = await confirm(device, id, 'Meo Con').expect(200);
    expect(again.body).toEqual(order);
    await release(device, id).expect(204);
    expect(await orders(device)).toEqual([order]);

    const cancelled = {
      ...order,
      status: 'cancelled',
      stayStatus: 'cancelled',
    };
    for (let i = 0; i < 2; i += 1) {
      expect((await cancel(device, id).expect(200)).body).toEqual(cancelled);
    }
    // Phản hồi xác nhận bị mất, đơn bị huỷ rồi khách bấm lại: thấy đơn đã huỷ.
    expect((await confirm(device, id).expect(200)).body).toEqual(cancelled);
    expect(await orders(device)).toEqual([cancelled]);
    expect(await taken()).toBe(0);
    expect(
      (
        await rows<{ action: string }>(
          'SELECT action FROM audit_log ORDER BY id',
        )
      ).map((r) => r.action),
    ).toEqual(['booking.held', 'booking.confirmed', 'booking.cancelled']);
  });

  it('quá 10 phút thì không xác nhận được', async () => {
    const device = newDevice();
    const id = await hold(device);
    await expire(id);
    expect(code(await confirm(device, id).expect(409))).toBe('hold_expired');
  });

  it('biệt danh rỗng hoặc chứa số điện thoại bị từ chối, chỗ vẫn giữ', async () => {
    const device = newDevice();
    const id = await hold(device);
    await confirm(device, id, '  ').expect(400);
    const response = await confirm(device, id, 'Goi 0900 000 000').expect(400);
    expect(code(response)).toBe('invalid_nickname');
    expect(response.text).not.toContain('0900');
    const wide = await confirm(device, id, '０９００００００００').expect(400);
    expect(code(wide)).toBe('invalid_nickname');
    expect(wide.text).not.toContain('０９００');
    expect(await statuses()).toEqual(['held']);
  });

  it('nhận sớm rồi chuyển phòng trước giờ hẹn: khách vẫn thấy đang ở, giờ vào như lúc đặt', async () => {
    const device = newDevice();
    const id = await hold(device);
    await confirm(device, id).expect(200);
    const [before] = await orders(device);
    const { rows: stay } = await pool.query<{ id: string }>(
      `UPDATE booking_rooms SET room_id = $2, status = 'checked_in', checked_in_at = now()
       WHERE booking_id = $1 RETURNING id`,
      [id, hotel.rooms[0]],
    );
    const [{ staffId }] = await rows<{ staffId: string }>(
      `SELECT id AS "staffId" FROM staff WHERE code = 'CHU'`,
    );
    await app
      .get(BookingService)
      .moveGuest({ hotelId: hotel.id, staffId }, stay[0].id, hotel.rooms[1]);

    const [after] = await orders(device);
    expect(after).toMatchObject({
      stayStatus: 'checked_in',
      startsAt: before.startsAt,
      endsAt: before.endsAt,
    });
  });

  it('đã nhận phòng hoặc đã qua giờ ra thì không huỷ được', async () => {
    const checkedIn = newDevice();
    const first = await hold(checkedIn);
    await confirm(checkedIn, first).expect(200);
    await pool.query(
      `UPDATE booking_rooms SET room_id = $2, status = 'checked_in', checked_in_at = starts_at
       WHERE booking_id = $1`,
      [first, hotel.rooms[0]],
    );
    expect(code(await cancel(checkedIn, first).expect(409))).toBe(
      'not_cancellable',
    );

    const late = newDevice();
    const second = await hold(late, { roomTypeId: hotel.deluxe });
    await confirm(late, second).expect(200);
    await pool.query(
      `UPDATE booking_rooms SET starts_at = now() - interval '3 hours',
         ends_at = now() - interval '1 hour' WHERE booking_id = $1`,
      [second],
    );
    expect(code(await cancel(late, second).expect(409))).toBe(
      'not_cancellable',
    );
  });
});

describe('huỷ đúng lúc quầy thao tác', () => {
  /** Quầy đang giữ khoá đơn và làm dở `desk`; khách bấm huỷ, phải chờ quầy xong. */
  async function cancelDuring(desk: string) {
    const device = newDevice();
    const id = await hold(device);
    await confirm(device, id).expect(200);
    const client = await pool.connect();
    let waiting: Promise<request.Response>;
    try {
      await client.query('BEGIN');
      await client.query('SELECT 1 FROM bookings WHERE id = $1 FOR UPDATE', [
        id,
      ]);
      waiting = Promise.resolve(cancel(device, id));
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
      await client.query(desk, [id]);
      await client.query('COMMIT');
    } catch (error) {
      await client.query('ROLLBACK');
      throw error;
    } finally {
      client.release();
    }
    return { device, response: await waiting };
  }

  it('quầy nhận phòng xong trước thì khách không huỷ được nữa', async () => {
    const { device, response } = await cancelDuring(
      `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = starts_at,
         room_id = (SELECT id FROM rooms WHERE room_type_id = booking_rooms.room_type_id LIMIT 1)
       WHERE booking_id = $1`,
    );
    expect(response.status).toBe(409);
    expect(code(response)).toBe('not_cancellable');
    expect(await orders(device)).toMatchObject([
      { status: 'confirmed', stayStatus: 'checked_in' },
    ]);
  });

  it('quầy huỷ xong trước thì giữ nguyên bên huỷ là khách sạn', async () => {
    const { response } = await cancelDuring(
      `UPDATE bookings SET status = 'cancelled', cancelled_by = 'hotel' WHERE id = $1`,
    );
    expect(response.status).toBe(200);
    expect(
      await rows('SELECT status, cancelled_by AS by FROM bookings'),
    ).toEqual([{ status: 'cancelled', by: 'hotel' }]);
  });
});

describe('mã check-in', () => {
  // Thay bộ sinh mã để ép trùng; mã thật ngẫu nhiên nên không ép được.
  const generate = (sql: string) =>
    pool.query(
      `CREATE OR REPLACE FUNCTION new_checkin_code() RETURNS text LANGUAGE sql VOLATILE AS $$ ${sql} $$`,
    );
  const codes = async () =>
    (
      await rows<{ code: string | null }>(
        'SELECT checkin_code AS code FROM bookings ORDER BY created_at',
      )
    ).map((r) => r.code);
  let original: string;

  beforeAll(async () => {
    [{ original }] = await rows<{ original: string }>(
      `SELECT pg_get_functiondef('new_checkin_code'::regproc) AS original`,
    );
  });
  afterEach(async () => {
    await pool.query(original);
  });

  it('giữ chỗ, nhả và hết hạn không tốn mã; xác nhận mới có mã', async () => {
    const device = newDevice();
    await release(device, await hold(device)).expect(204);
    await hold(device);
    const id = await hold(device, { roomTypeId: hotel.deluxe });
    expect(await codes()).toEqual([null, null, null]);
    const order = (await confirm(device, id).expect(200)).body as Order;
    expect(order.checkinCode).toMatch(/^[0-9]{6}$/);
    expect(await codes()).toEqual([null, null, order.checkinCode]);
  });

  it('nhiều máy xác nhận cùng lúc không trùng mã', async () => {
    // 8 đơn rút từ 20 mã: gần như chắc chắn có lúc rút trùng.
    await generate(`SELECT lpad(floor(random() * 20)::text, 6, '0')`);
    const held = await Promise.all(
      Array.from({ length: 8 }, async (_, i) => {
        const device = newDevice();
        const slot = Math.floor(i / 2) * 4;
        return {
          device,
          id: await hold(device, {
            startsAt: time(slot),
            endsAt: time(slot + 2),
          }),
        };
      }),
    );
    const confirmed = await Promise.all(
      held.map(({ device, id }) => confirm(device, id).expect(200)),
    );
    expect(
      new Set(confirmed.map((r) => (r.body as Order).checkinCode)).size,
    ).toBe(8);
  });

  it('hết lượt thử thì 503, chỗ vẫn giữ và xác nhận lại được', async () => {
    await generate(`SELECT '000001'`);
    const first = newDevice();
    await confirm(first, await hold(first)).expect(200);

    const second = newDevice();
    const id = await hold(second);
    const response = await confirm(second, id).expect(503);
    expect(code(response)).toBe('checkin_code_unavailable');
    expect(await statuses()).toEqual(['confirmed', 'held']);

    await pool.query(original);
    await confirm(second, id).expect(200);
  });

  it('mã đang được đơn khác xác nhận dở thì không chờ', async () => {
    await generate(`SELECT '000001'`);
    const [first, second] = [newDevice(), newDevice()];
    const [a, b] = [
      await hold(first),
      await hold(second, { roomTypeId: hotel.deluxe }),
    ];
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(
        `UPDATE bookings SET status = 'confirmed' WHERE id = $1`,
        [a],
      );
      await confirm(second, b).expect(503);
    } finally {
      await client.query('ROLLBACK');
      client.release();
    }
    await confirm(second, b).expect(200);
  });

  it('đơn huỷ trả lại mã nhưng khách vẫn xem được mã cũ', async () => {
    await generate(`SELECT '000001'`);
    const [first, second] = [newDevice(), newDevice()];
    const id = await hold(first);
    await confirm(first, id).expect(200);
    await cancel(first, id).expect(200);
    await confirm(second, await hold(second)).expect(200);
    for (const device of [first, second]) {
      expect(await orders(device)).toMatchObject([{ checkinCode: '000001' }]);
    }
  });
});

describe('quầy nhận đơn của khách', () => {
  let staffToken: string;

  beforeAll(async () => {
    const password = 'mat-khau-dung-1';
    const hash = await app
      .get(PasswordHasher, { strict: false })
      .hash(password);
    await pool.query(`UPDATE hotels SET code = 'KSA' WHERE id = $1`, [
      hotel.id,
    ]);
    await pool.query(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, 'LT', 'Le Tan', 'receptionist', $2, false)`,
      [hotel.id, hash],
    );
    const response = await send('post', '/auth/login', undefined, {
      hotelCode: 'KSA',
      staffCode: 'LT',
      password,
    }).expect(200);
    staffToken = (response.body as { token: string }).token;
  });

  const desk = async (path: string) =>
    (
      await send('get', path)
        .set('Authorization', `Bearer ${staffToken}`)
        .expect(200)
    ).body as unknown;
  const waiting = () => desk('/bookings?awaitingAck=true');

  it('giữ chỗ chưa cần nhận; xác nhận thì chờ nhận; khách huỷ thì đóng', async () => {
    const device = newDevice();
    const id = await hold(device);
    expect(await desk(`/bookings/${id}`)).toMatchObject({
      ack: null,
      quotedPriceVnd: null,
    });
    expect(await waiting()).toEqual([]);

    const confirmed = await confirm(device, id).expect(200);
    const order = confirmed.body as Order;
    expect(await waiting()).toMatchObject([
      {
        bookingId: id,
        checkinCode: order.checkinCode,
        ack: { status: 'waiting', acknowledgedBy: null },
      },
    ]);

    await send('post', `/bookings/${id}/acknowledge`)
      .set('Authorization', `Bearer ${staffToken}`)
      .expect(200);
    // Khách không thấy quầy đã nhận hay ai nhận.
    expect(await orders(device)).toEqual([order]);
    expect(order).not.toHaveProperty('ack');
  });

  it('chụp giá lúc giữ chỗ, xác nhận giữ nguyên dù bảng giá đổi; quầy thấy giá đã báo', async () => {
    await pool.query(
      `INSERT INTO room_type_rates (room_type_id, hotel_id, hour_first_hours,
         hour_first_vnd, hour_extra_vnd, night_vnd, day_vnd)
       VALUES ($1, $2, 1, 100000, 30000, 300000, 450000)`,
      [hotel.standard, hotel.id],
    );
    try {
      const device = newDevice();
      // 2 giờ: gói 1 giờ đầu + 1 giờ thêm.
      const held = (await holdCall(device).expect(201)).body as Hold;
      expect(held.priceVnd).toBe(130_000);
      await pool.query(
        `UPDATE room_type_rates SET hour_first_vnd = 999000 WHERE room_type_id = $1`,
        [hotel.standard],
      );
      // Gửi lại đúng chỗ đang giữ vẫn ra giá đã báo.
      const again = (await holdCall(device).expect(201)).body as Hold;
      expect(again).toMatchObject({ holdId: held.holdId, priceVnd: 130_000 });
      const order = (await confirm(device, held.holdId).expect(200))
        .body as Order;
      expect(order.priceVnd).toBe(130_000);
      expect(await orders(device)).toMatchObject([{ priceVnd: 130_000 }]);
      expect(await desk(`/bookings/${held.holdId}`)).toMatchObject({
        quotedPriceVnd: 130_000,
      });
      // Không ghi vào giá thật dùng đối soát.
      expect(
        await rows('SELECT quoted_price_vnd, list_price_vnd FROM bookings'),
      ).toEqual([{ quoted_price_vnd: '130000', list_price_vnd: null }]);

      // Hạng chưa có giá: không bịa giá.
      const other = (
        await holdCall(newDevice(), { roomTypeId: hotel.deluxe }).expect(201)
      ).body as Hold;
      expect(other.priceVnd).toBeNull();
    } finally {
      await pool.query('DELETE FROM room_type_rates');
    }
  });

  it('giá riêng: chụp lúc giữ chỗ, đổi luật không đổi đơn; hết hạn giữ lại thì giá mới', async () => {
    await pool.query(
      `INSERT INTO room_type_rates (room_type_id, hotel_id, hour_first_hours,
         hour_first_vnd, hour_extra_vnd, night_vnd, day_vnd)
       VALUES ($1, $2, 1, 100000, 30000, 300000, 450000)`,
      [hotel.standard, hotel.id],
    );
    await pool.query(
      `INSERT INTO room_rate_rules (hotel_id, room_type_id, name, weekdays, hour_first_hours,
         hour_first_vnd, hour_extra_vnd, night_vnd, day_vnd)
       VALUES ($1, $2, 'Moi ngay', '{1,2,3,4,5,6,7}', 1, 200000, 50000, 1, 1)`,
      [hotel.id, hotel.standard],
    );
    try {
      const device = newDevice();
      const held = (await holdCall(device).expect(201)).body as Hold;
      expect(held.priceVnd).toBe(250_000);
      await pool.query('UPDATE room_rate_rules SET hour_first_vnd = 700000');
      const again = (await holdCall(device).expect(201)).body as Hold;
      expect(again).toMatchObject({ holdId: held.holdId, priceVnd: 250_000 });

      // Chỗ cũ hết hạn: giữ lại là chỗ mới, giá theo luật đang có, tồn phòng không tính đôi.
      await expire(held.holdId);
      const fresh = (await holdCall(device).expect(201)).body as Hold;
      expect(fresh.holdId).not.toBe(held.holdId);
      expect(fresh.priceVnd).toBe(750_000);
      expect(await taken()).toBe(1);

      await pool.query('DELETE FROM room_rate_rules');
      const order = (await confirm(device, fresh.holdId).expect(200))
        .body as Order;
      expect(order.priceVnd).toBe(750_000);

      // Phòng cuối của hạng: hai máy giữ cùng lúc thì chỉ một máy được.
      const race = await Promise.all(
        [newDevice(), newDevice()].map((d) => holdCall(d).then((r) => r)),
      );
      expect(race.map((r) => r.status).toSorted((a, b) => a - b)).toEqual([
        201, 409,
      ]);
      expect(await taken()).toBe(2);
    } finally {
      await pool.query('DELETE FROM room_rate_rules');
      await pool.query('DELETE FROM room_type_rates');
    }
  });

  it('khách huỷ trước khi quầy bấm nhận thì dòng chờ đóng', async () => {
    const device = newDevice();
    const id = await hold(device);
    await confirm(device, id).expect(200);
    await cancel(device, id).expect(200);
    const { rows: by } = await pool.query<{ by: string }>(
      'SELECT cancelled_by AS by FROM bookings WHERE id = $1',
      [id],
    );
    expect(by[0].by).toBe('guest');
    expect(await desk(`/bookings/${id}`)).toMatchObject({
      status: 'cancelled',
      ack: { status: 'closed' },
    });
    expect(await waiting()).toEqual([]);
  });

  it('quầy không xác nhận hộ chỗ khách đang giữ; khách vẫn xác nhận được', async () => {
    const device = newDevice();
    const id = await hold(device);
    const deskConfirm = () =>
      send('post', `/bookings/${id}/confirm`).set(
        'Authorization',
        `Bearer ${staffToken}`,
      );
    const refused = await deskConfirm().expect(409);
    expect((refused.body as { message: string }).message).toContain('trên app');
    expect(await statuses()).toEqual(['held']);

    const order = (await confirm(device, id).expect(200)).body as Order;
    expect(order.nickname).toBe(NICKNAME);
    // Khách đã xác nhận thì quầy bấm lại vẫn coi như thành công, không đổi gì.
    await deskConfirm().expect(200);
    expect(await orders(device)).toEqual([order]);
  });

  it('khách không tự đặt được cờ cần nhận đơn', async () => {
    const device = newDevice();
    await holdCall(device, { needsAck: false }).expect(400);
    const id = await hold(device);
    await send('post', `/public/holds/${id}/confirm`, device, {
      nickname: NICKNAME,
      needsAck: false,
    }).expect(400);
    expect(await rows('SELECT needs_ack FROM bookings')).toEqual([
      { needs_ack: true },
    ]);
  });
});

describe('khách sạn không nhận đặt trên app', () => {
  let areaId: string;
  /** Bỏ khu vực = khách sạn rời app. Luôn gắn lại sau mỗi test. */
  const unlist = () =>
    pool.query('UPDATE hotels SET area_id = NULL WHERE id = $1', [hotel.id]);

  beforeAll(async () => {
    [{ areaId }] = await rows<{ areaId: string }>(
      `SELECT area_id AS "areaId" FROM hotels WHERE id = '${hotel.id}'`,
    );
  });

  afterEach(async () => {
    await pool.query('UPDATE hotels SET area_id = $2 WHERE id = $1', [
      hotel.id,
      areaId,
    ]);
  });

  it('không có hoặc chưa nhận đặt thì 404 và không lưu gì', async () => {
    const unknown = await holdCall(newDevice(), { hotelId: UNKNOWN }).expect(
      404,
    );
    expect(code(unknown)).toBe('hotel_not_found');
    await unlist();
    const hidden = await holdCall(newDevice()).expect(404);
    expect(code(hidden)).toBe('hotel_not_found');
    expect(await statuses()).toEqual([]);
  });

  it('chỗ đã giữ và đơn đã có vẫn gửi lại, nhả, xác nhận, huỷ được', async () => {
    const device = newDevice();
    const other = newDevice();
    const id = await hold(device);
    const otherId = await hold(other, { roomTypeId: hotel.deluxe });
    await unlist();

    // Gửi lại đúng chỗ đang giữ: nhận lại chỗ cũ.
    const again = await holdCall(device).expect(201);
    expect((again.body as Hold).holdId).toBe(id);
    // Giữ chỗ khác: từ chối, chỗ cũ vẫn còn.
    expect(code(await holdCall(device, { endsAt: time(2) }).expect(404))).toBe(
      'hotel_not_found',
    );
    expect(await statuses()).toEqual(['held', 'held']);

    await confirm(other, otherId).expect(200);
    await release(device, id).expect(204);
    expect(await statuses()).toEqual(['expired', 'confirmed']);
    await cancel(other, otherId).expect(200);
    expect(await statuses()).toEqual(['expired', 'cancelled']);
  });
});

describe('giới hạn đơn chưa nhận phòng của một máy (câu 75)', () => {
  /** Đơn đã xác nhận của `device`, đặt bằng máy khác rồi đổi mã. */
  const booked = async (device: string) => {
    const helper = newDevice();
    const id = await hold(helper);
    await confirm(helper, id).expect(200);
    await pool.query(`UPDATE bookings SET device_hash = $2 WHERE id = $1`, [
      id,
      createHash('sha256').update(device).digest(),
    ]);
    return id;
  };
  /** Dời sang ngày riêng để không hết phòng ở khung giờ đang thử. */
  const shift = (id: string, days: number) =>
    pool.query(
      `UPDATE booking_rooms SET starts_at = starts_at + make_interval(days => $2),
         ends_at = ends_at + make_interval(days => $2) WHERE booking_id = $1`,
      [id, days],
    );

  it('đủ 3 đơn thì không giữ thêm; chỗ đang giữ vẫn nhận lại và xác nhận được; huỷ bớt thì đặt tiếp', async () => {
    const device = newDevice();
    const ids: string[] = [];
    for (const day of [1, 2]) {
      const id = await booked(device);
      await shift(id, day);
      ids.push(id);
    }
    const third = await hold(device);
    expect(await hold(device)).toBe(third);
    await confirm(device, third).expect(200);

    const before = await statuses();
    const refused = await holdCall(device, {
      roomTypeId: hotel.deluxe,
    }).expect(409);
    expect(code(refused)).toBe('too_many_bookings');
    expect(await statuses()).toEqual(before);
    // Máy khác không bị ảnh hưởng.
    await hold(newDevice(), { roomTypeId: hotel.deluxe }).then((id) =>
      expire(id),
    );

    await cancel(device, ids[0]).expect(200);
    await hold(device, { roomTypeId: hotel.deluxe });
  });

  it('đơn đã nhận phòng, không đến hoặc đã qua giờ ra thì không tính', async () => {
    const device = newDevice();
    for (const [day, sql] of [
      [1, `status = 'no_show'`],
      [
        2,
        `starts_at = now() - interval '3 hours', ends_at = now() - interval '1 hour'`,
      ],
      [3, null],
      [4, null],
    ] as const) {
      const id = await booked(device);
      await shift(id, day);
      if (sql) {
        await pool.query(
          `UPDATE booking_rooms SET ${sql} WHERE booking_id = $1`,
          [id],
        );
      }
    }
    await hold(device);
  });

  it('gửi nhiều yêu cầu cùng lúc cũng không vượt', async () => {
    const device = newDevice();
    for (const day of [1, 2]) await shift(await booked(device), day);
    const id = await hold(device);
    const [, next] = await Promise.all([
      confirm(device, id),
      holdCall(device, { roomTypeId: hotel.deluxe }),
    ]);
    const { rows: n } = await pool.query(
      `SELECT count(*)::int AS n FROM bookings
       WHERE device_hash = $1 AND status IN ('held', 'confirmed')`,
      [createHash('sha256').update(device).digest()],
    );
    expect(n).toEqual([{ n: 3 }]);
    // Giữ trước thì được chỗ mới (chỗ cũ bị nhả), xác nhận trước thì đã đủ 3 đơn.
    expect(next.status === 201 ? null : code(next)).toBe(
      next.status === 201 ? null : 'too_many_bookings',
    );
  });
});

describe('chặn máy hay không đến', () => {
  let other: Hotel;

  beforeAll(async () => {
    const [{ id }] = await rows<{ id: string }>(
      `INSERT INTO hotels (name, code, area_id)
       SELECT 'KSB', 'KSB', area_id FROM hotels WHERE code = 'KSA'
       RETURNING id`,
    );
    await pool.query(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash)
       VALUES ($1, 'CHU', 'Chu', 'owner', 'khong-dung')`,
      [id],
    );
    const [{ id: standard }] = (
      await pool.query<{ id: string }>(
        `INSERT INTO room_types (hotel_id, code, name)
         VALUES ($1, 'STANDARD', 'Standard') RETURNING id`,
        [id],
      )
    ).rows;
    const room = await pool.query<{ id: string }>(
      `INSERT INTO rooms (hotel_id, room_type_id, code)
       VALUES ($1, $2, '301') RETURNING id`,
      [id, standard],
    );
    other = { id, standard, deluxe: standard, rooms: [room.rows[0].id] };
  });

  const hash = (device: string) => createHash('sha256').update(device).digest();
  /**
   * Đơn từ app của `device` bị quầy chốt không đến, giờ hẹn cách đây `ago`. Đặt bằng máy
   * khác rồi đổi mã máy, để chỗ đang giữ của `device` (nếu có) không bị nhả.
   */
  const noShow = async (
    device: string,
    { ago = '1 day', change = {} }: { ago?: string; change?: object } = {},
  ) => {
    const helper = newDevice();
    const id = await hold(helper, change);
    await confirm(helper, id).expect(200);
    await pool.query(
      `UPDATE booking_rooms SET status = 'no_show',
         starts_at = now() - $2::interval, ends_at = now() - $2::interval + interval '2 hours'
       WHERE booking_id = $1`,
      [id, ago],
    );
    await pool.query('UPDATE bookings SET device_hash = $2 WHERE id = $1', [
      id,
      hash(device),
    ]);
    return id;
  };
  const refused = async (device: string, change?: object) => {
    const response = await holdCall(device, change).expect(403);
    expect(code(response)).toBe('booking_restricted');
    // Không nói lý do hay số lần.
    const { message } = response.body as { message: string };
    expect(message).not.toMatch(/không đến|no.?show|\d/i);
    expect(response.text).not.toMatch(/no.?show/i);
  };

  it('không đến 1 lần vẫn giữ được; 2 lần thì chặn giữ chỗ mới, máy khác không sao', async () => {
    const device = newDevice();
    await noShow(device);
    const id = await hold(device);
    await release(device, id).expect(204);

    await noShow(device, {
      change: { hotelId: other.id, roomTypeId: other.standard },
    });
    const before = await statuses();
    await refused(device);
    await refused(device, { roomTypeId: hotel.deluxe });
    expect(await statuses()).toEqual(before);
    await hold(newDevice());
  });

  it('hạng phòng của khách sạn khác thì 400, chỗ đang giữ không mất', async () => {
    const device = newDevice();
    const id = await hold(device);
    const mixed = await holdCall(device, { roomTypeId: other.standard });
    const unknown = await holdCall(device, { roomTypeId: UNKNOWN });
    expect(mixed.status).toBe(400);
    expect(mixed.body).toEqual(unknown.body);
    expect(await statuses()).toEqual(['held']);
    await confirm(device, id).expect(200);
  });

  it('cọc/OTP đang tắt: gửi bằng chứng giả vẫn bị chặn như cũ', async () => {
    const device = newDevice();
    await noShow(device);
    await noShow(device);
    const response = await holdCall(device)
      .set('x-guest-verification', 'fake-ok')
      .expect(403);
    expect(code(response)).toBe('booking_restricted');
    expect(response.body).not.toHaveProperty('verification');
  });

  it('không tính đơn huỷ, đơn quá 90 ngày, lượt đã nhận phòng sau khi chốt', async () => {
    const device = newDevice();
    await noShow(device);
    const cancelled = await noShow(device);
    await pool.query(`UPDATE bookings SET status = 'cancelled' WHERE id = $1`, [
      cancelled,
    ]);
    await noShow(device, { ago: '91 days' });
    const arrived = await noShow(device);
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', room_id = $2,
         checked_in_at = starts_at WHERE booking_id = $1`,
      [arrived, hotel.rooms[0]],
    );
    await hold(device);
  });

  it('chỗ đang giữ và đơn đã có không bị ảnh hưởng', async () => {
    const device = newDevice();
    const booked = await hold(device, { roomTypeId: hotel.deluxe });
    await confirm(device, booked).expect(200);
    const id = await hold(device);
    await noShow(device, { change: { startsAt: time(8), endsAt: time(10) } });
    await noShow(device, { change: { startsAt: time(8), endsAt: time(10) } });

    // Gửi lại đúng chỗ đang giữ: nhận lại chỗ cũ. Chỗ khác: từ chối, chỗ cũ còn nguyên.
    expect(((await holdCall(device).expect(201)).body as Hold).holdId).toBe(id);
    await refused(device, { endsAt: time(2) });
    expect((await orders(device)).map((order) => order.id)).toContain(booked);
    await confirm(device, id).expect(200);
    await cancel(device, booked).expect(200);
    await cancel(device, id).expect(200);
  });

  describe('quản trị hệ thống mở tay (xoá nợ)', () => {
    let adminToken: string;
    const unblock = (
      payload: object,
      token: string | undefined = adminToken,
    ) => {
      const call = request(app.getHttpServer())
        .post('/platform/guest-devices/unblock')
        .set('x-forwarded-for', newIp());
      if (token) call.set('Authorization', `Bearer ${token}`);
      return call.send(payload);
    };
    const bookingCode = async (id: string) =>
      (
        await pool.query<{ code: string }>(
          'SELECT code FROM bookings WHERE id = $1',
          [id],
        )
      ).rows[0].code;
    const audit = async () =>
      (
        await pool.query<{ actor_id: string; target: string; details: object }>(
          `SELECT actor_id, target_type || ':' || target_id AS target, details
           FROM platform_audit_log WHERE action = 'guest_device.no_show_reset'
           ORDER BY id`,
        )
      ).rows;

    beforeAll(async () => {
      const { PlatformAdminService } =
        await import('../src/platform/platform-admin.service.js');
      adminToken = (
        await app
          .get(PlatformAdminService)
          .grant({ code: 'QTNS', displayName: 'Quản trị' })
      ).token;
    });

    it('xoá nợ: giữ chỗ lại được, lượt cũ không đổi trạng thái, nhật ký chỉ có mã đơn và số lượt', async () => {
      const device = newDevice();
      const first = await noShow(device);
      const last = await noShow(device, {
        change: { hotelId: other.id, roomTypeId: other.standard },
      });
      await refused(device);

      const before = (await audit()).length;
      const lastCode = await bookingCode(last);
      // Mã đơn ở khách sạn khác vẫn mở đúng máy đó (đếm ở mọi khách sạn).
      const response = await unblock({
        hotelCode: 'ksb',
        bookingCode: lastCode.toLowerCase(),
      }).expect(200);
      expect(response.body).toEqual({
        bookingId: last,
        noShows: 2,
        resetAt: expect.any(String),
      });
      expect(response.text).not.toContain(hash(device).toString('hex'));
      const entries = (await audit()).slice(before);
      expect(entries).toEqual([
        {
          actor_id: expect.any(String),
          target: `booking:${last}`,
          details: { bookingCode: lastCode, noShows: 2 },
        },
      ]);
      expect(JSON.stringify(entries)).not.toContain(NICKNAME);
      expect(JSON.stringify(entries)).not.toContain(
        hash(device).toString('hex'),
      );
      // Không đổi trạng thái lượt không đến: tiền và báo cáo giữ nguyên.
      const { rows: kept } = await pool.query<{ status: string }>(
        `SELECT status FROM booking_rooms WHERE booking_id = ANY($1::uuid[])`,
        [[first, last]],
      );
      expect(kept.map((r) => r.status)).toEqual(['no_show', 'no_show']);

      const id = await hold(device);
      await release(device, id).expect(204);
    });

    it('lượt có giờ hẹn trước mốc không tính; tái phạm sau mốc thì chặn lại', async () => {
      const device = newDevice();
      const old = await noShow(device, { ago: '1 day' });
      await noShow(device, { ago: '2 days' });
      await refused(device);
      await unblock({
        hotelCode: 'KSA',
        bookingCode: await bookingCode(old),
      }).expect(200);
      // Dời mốc về 12 giờ trước: hai lượt cũ (1 và 2 ngày) vẫn ở trước mốc.
      await pool.query(
        `UPDATE guest_no_show_resets SET reset_at = now() - interval '12 hours'
         WHERE device_hash = $1`,
        [hash(device)],
      );
      await hold(device).then((held) => release(device, held).expect(204));
      // Một lượt sau mốc: chưa tới ngưỡng 2.
      await noShow(device, { ago: '1 hour' });
      await hold(device).then((held) => release(device, held).expect(204));
      // Lượt thứ hai sau mốc: chặn lại.
      await noShow(device, { ago: '2 hours' });
      await refused(device);
      // Máy khác không bị ảnh hưởng bởi mốc của máy này.
      await hold(newDevice());
    });

    it('không có đơn thì 404; đơn không từ app thì 409; không ghi gì', async () => {
      const before = await audit();
      const response = await unblock({
        hotelCode: 'KSA',
        bookingCode: 'ZZZZZZ',
      }).expect(404);
      expect(code(response)).toBe('booking_not_found');

      const [{ code: zalo }] = (
        await pool.query<{ code: string }>(
          `INSERT INTO bookings (hotel_id, channel_code, guest_full_name, status)
           VALUES ($1, 'zalo', 'nguyen van a', 'confirmed') RETURNING code`,
          [hotel.id],
        )
      ).rows;
      expect(
        code(
          await unblock({ hotelCode: 'KSA', bookingCode: zalo }).expect(409),
        ),
      ).toBe('not_guest_app_booking');
      expect(await audit()).toEqual(before);
    });

    it('dữ liệu sai thì 400; không có token quản trị hệ thống thì 401', async () => {
      await unblock({ hotelCode: 'KSA' }).expect(400);
      await unblock({ hotelCode: 'KSA', bookingCode: 'ABC234', x: 1 }).expect(
        400,
      );
      await unblock({ hotelCode: 'KSA', bookingCode: 'ABC234' }, '').expect(
        401,
      );
      await unblock(
        { hotelCode: 'KSA', bookingCode: 'ABC234' },
        'token-khong-ton-tai',
      ).expect(401);
    });
  });

  // Bật OTP với nhà cung cấp giả trên một app riêng (cấu hình đọc lúc tạo app).
  describe('bật OTP với nhà cung cấp giả', () => {
    let main: INestApplication<App>;
    beforeAll(async () => {
      main = app;
      process.env.GUEST_VERIFICATION_MODE = 'otp';
      process.env.GUEST_VERIFICATION_PROVIDER = 'fake';
      process.env.GUEST_VERIFICATION_MAX_ATTEMPTS = '5';
      process.env.GUEST_VERIFICATION_WINDOW_MINUTES = '60';
      process.env.GUEST_VERIFICATION_MAX_PROVIDER_ERRORS = '3';
      try {
        const { AppModule } = await import('../src/app.module.js');
        app = (
          await Test.createTestingModule({ imports: [AppModule] }).compile()
        ).createNestApplication<INestApplication<App>>();
        app.getHttpAdapter().getInstance().set('trust proxy', true);
        await app.init();
      } finally {
        process.env.GUEST_VERIFICATION_MODE = 'off';
        delete process.env.GUEST_VERIFICATION_PROVIDER;
        delete process.env.GUEST_VERIFICATION_MAX_ATTEMPTS;
        delete process.env.GUEST_VERIFICATION_WINDOW_MINUTES;
        delete process.env.GUEST_VERIFICATION_MAX_PROVIDER_ERRORS;
      }
    }, 60_000);
    afterAll(async () => {
      if (app !== main) await app?.close();
      app = main;
    });

    it('máy bị chặn: thiếu hoặc sai bằng chứng thì cần OTP, đúng thì giữ được', async () => {
      const device = newDevice();
      await noShow(device);
      await noShow(device);
      for (const proof of [undefined, 'sai']) {
        const call = holdCall(device);
        if (proof) call.set('x-guest-verification', proof);
        const response = await call.expect(403);
        expect(code(response)).toBe('verification_required');
        expect(response.body).toMatchObject({ verification: { kind: 'otp' } });
        expect(response.text).not.toMatch(/no.?show|không đến/i);
      }
      await holdCall(device).set('x-guest-verification', 'fake-ok').expect(201);
    });

    const blocked = async () => {
      const device = newDevice();
      await noShow(device);
      await noShow(device);
      return device;
    };
    const withProof = (device: string, proof: string, change?: object) =>
      holdCall(device, change).set('x-guest-verification', proof);
    const needsOtp = async (call: request.Test) =>
      expect(code(await call.expect(403))).toBe('verification_required');
    const attempts = async (device: string) =>
      (
        await pool.query<{ attempts: number }>(
          'SELECT attempts FROM guest_verification_attempts WHERE device_hash = $1',
          [hash(device)],
        )
      ).rows[0]?.attempts;
    const counts = async (device: string) =>
      (
        await pool.query<{ attempts: number; provider_errors: number }>(
          `SELECT attempts, provider_errors FROM guest_verification_attempts
           WHERE device_hash = $1`,
          [hash(device)],
        )
      ).rows[0];
    const unavailable = async (call: request.Test) =>
      expect(code(await call.expect(503))).toBe('verification_unavailable');

    it('nhà cung cấp lỗi tạm: 503, không tính lần thử, bằng chứng đúng sau đó vẫn qua', async () => {
      const device = await blocked();
      for (const proof of ['fake-loi-1', 'fake-loi-2']) {
        await unavailable(withProof(device, proof));
      }
      expect(await counts(device)).toEqual({ attempts: 0, provider_errors: 2 });
      await needsOtp(withProof(device, 'sai'));
      expect(await counts(device)).toEqual({ attempts: 1, provider_errors: 2 });
      await withProof(device, 'fake-ok-sau-loi').expect(201);
    });

    it('cố tình gây lỗi: quá trần lỗi thì lỗi lại tính lần thử, không thử vô hạn được', async () => {
      const device = await blocked();
      for (let i = 0; i < 3; i++) {
        await unavailable(withProof(device, `fake-loi-${i}`));
      }
      expect(await counts(device)).toEqual({ attempts: 0, provider_errors: 3 });
      for (let i = 0; i < 5; i++) {
        await unavailable(withProof(device, `fake-loi-qua-tran-${i}`));
      }
      expect(await counts(device)).toEqual({ attempts: 5, provider_errors: 3 });
      // Hết lần thử: không gọi nhà cung cấp nữa, bằng chứng đúng cũng bị từ chối.
      await needsOtp(withProof(device, 'fake-loi-them'));
      await needsOtp(withProof(device, 'fake-ok-qua-tran'));

      // Cửa sổ mới: đếm lại cả số lần lỗi.
      await pool.query(
        `UPDATE guest_verification_attempts
         SET window_start = now() - interval '61 minutes' WHERE device_hash = $1`,
        [hash(device)],
      );
      await unavailable(withProof(device, 'fake-loi-cua-so-moi'));
      expect(await counts(device)).toEqual({ attempts: 0, provider_errors: 1 });
      await withProof(device, 'fake-ok-qua-tran').expect(201);
    });

    it('máy không bị chặn thì không cần OTP, gửi kèm cũng không tính lần thử', async () => {
      const device = newDevice();
      await hold(device);
      await withProof(device, 'fake-ok-khong-chan', {
        roomTypeId: hotel.deluxe,
      }).expect(201);
      expect(await attempts(device)).toBeUndefined();
    });

    it('bằng chứng tiêu một lần: gửi lại đúng chỗ thì nhận lại chỗ cũ, chỗ khác hay máy khác thì không', async () => {
      const device = await blocked();
      const first = (await withProof(device, 'fake-ok-a').expect(201))
        .body as Hold;
      // Mất mạng, app gửi lại y hệt: cùng chỗ, không tiêu thêm.
      const again = (await withProof(device, 'fake-ok-a').expect(201))
        .body as Hold;
      expect(again.holdId).toBe(first.holdId);
      // Gửi lại đúng chỗ: không gọi nhà cung cấp, không tốn lần thử (kể cả bằng chứng
      // khác hay nhà cung cấp đang lỗi: chỗ cũ không cần bằng chứng).
      expect(await attempts(device)).toBe(1);
      for (const proof of ['sai', 'fake-loi']) {
        const resent = (await withProof(device, proof).expect(201))
          .body as Hold;
        expect(resent.holdId).toBe(first.holdId);
      }
      expect(await attempts(device)).toBe(1);
      const used = await pool.query<{ booking_id: string }>(
        'SELECT booking_id FROM guest_verifications',
      );
      expect(used.rows).toEqual([{ booking_id: first.holdId }]);

      // Dùng lại cho chỗ khác: từ chối, chỗ cũ còn nguyên.
      const before = await statuses();
      await needsOtp(withProof(device, 'fake-ok-a', { endsAt: time(2) }));
      expect(await statuses()).toEqual(before);
      await needsOtp(withProof(await blocked(), 'fake-ok-a'));
      expect(
        (await pool.query('SELECT 1 FROM guest_verifications')).rowCount,
      ).toBe(1);

      // Bằng chứng mới thì đổi chỗ được, chỗ cũ được nhả.
      const next = (
        await withProof(device, 'fake-ok-b', { endsAt: time(2) }).expect(201)
      ).body as Hold;
      expect(next.holdId).not.toBe(first.holdId);
      await confirm(device, next.holdId).expect(200);
    });

    it('OTP không phải tiền: khách huỷ đơn thì không đánh dấu cần hoàn', async () => {
      const device = await blocked();
      const id = (await withProof(device, 'fake-ok-otp-huy').expect(201))
        .body as Hold;
      await confirm(device, id.holdId).expect(200);
      await cancel(device, id.holdId).expect(200);
      expect(
        await rows(
          'SELECT amount_vnd, refund_reason, refund_marked_at FROM guest_verifications',
        ),
      ).toEqual([
        { amount_vnd: null, refund_reason: null, refund_marked_at: null },
      ]);
    });

    it('quá số lần thử trong cửa sổ thì bằng chứng đúng cũng bị từ chối, hết cửa sổ thì thử lại được', async () => {
      const device = await blocked();
      for (const proof of ['sai-1', 'sai-2', 'sai-3', 'sai-4', 'sai-5']) {
        await needsOtp(withProof(device, proof));
      }
      expect(await attempts(device)).toBe(5);
      const response = await withProof(device, 'fake-ok-c').expect(403);
      expect(code(response)).toBe('verification_required');
      expect(response.text).not.toMatch(/lần|\d+ ?phút|attempt/i);
      expect(
        (await pool.query('SELECT 1 FROM guest_verifications')).rowCount,
      ).toBe(0);

      await pool.query(
        `UPDATE guest_verification_attempts
         SET window_start = now() - interval '61 minutes' WHERE device_hash = $1`,
        [hash(device)],
      );
      await withProof(device, 'fake-ok-c').expect(201);
      expect(await attempts(device)).toBe(1);
    });
  });

  // Câu 38, phương án A: cọc đã trả mà chỗ giữ hết hạn/đổi ngày thì dùng lại cho chỗ mới.
  describe('bật cọc với nhà cung cấp giả: dùng lại cọc', () => {
    let main: INestApplication<App>;
    beforeAll(async () => {
      main = app;
      process.env.GUEST_VERIFICATION_MODE = 'deposit';
      process.env.GUEST_VERIFICATION_PROVIDER = 'fake';
      process.env.GUEST_DEPOSIT_VND = '50000';
      try {
        const { AppModule } = await import('../src/app.module.js');
        app = (
          await Test.createTestingModule({ imports: [AppModule] }).compile()
        ).createNestApplication<INestApplication<App>>();
        app.getHttpAdapter().getInstance().set('trust proxy', true);
        await app.init();
      } finally {
        process.env.GUEST_VERIFICATION_MODE = 'off';
        delete process.env.GUEST_VERIFICATION_PROVIDER;
        delete process.env.GUEST_DEPOSIT_VND;
      }
    }, 60_000);
    afterAll(async () => {
      if (app !== main) await app?.close();
      app = main;
    });

    const blocked = async () => {
      const device = newDevice();
      await noShow(device);
      await noShow(device);
      return device;
    };
    const withProof = (device: string, proof: string, change?: object) =>
      holdCall(device, change).set('x-guest-verification', proof);
    const held = async (device: string, proof: string, change?: object) =>
      ((await withProof(device, proof, change).expect(201)).body as Hold)
        .holdId;
    const needsDeposit = async (call: request.Test) => {
      const response = await call.expect(403);
      expect(code(response)).toBe('verification_required');
      expect(response.body).toMatchObject({
        verification: { kind: 'deposit', amountVnd: 50000 },
      });
    };
    /** Chỗ đang gắn bằng chứng, và trạng thái của nó. */
    const owner = async (proof: string) =>
      (
        await pool.query<{ id: string; status: string; amount: number }>(
          `SELECT b.id, b.status, v.amount_vnd AS amount
           FROM guest_verifications v JOIN bookings b ON b.id = v.booking_id
           WHERE v.reference_hash = $1`,
          [createHash('sha256').update(proof).digest()],
        )
      ).rows;
    const statusOf = async (id: string) =>
      (
        await pool.query<{ status: string }>(
          'SELECT status FROM bookings WHERE id = $1',
          [id],
        )
      ).rows[0].status;
    const moves = async () =>
      (
        await pool.query<{ from: string; to: string }>(
          `SELECT from_booking_id AS "from", to_booking_id AS "to"
           FROM guest_verification_moves ORDER BY seq`,
        )
      ).rows;
    /** Chỗ giữ còn sống hoặc đơn đã xác nhận của máy (không tính đơn không đến). */
    const live = async (device: string) =>
      (
        await pool.query<{ id: string }>(
          `SELECT b.id FROM bookings b
           WHERE b.device_hash = $1 AND b.status IN ('held', 'confirmed')
             AND NOT EXISTS (SELECT 1 FROM booking_rooms br
               WHERE br.booking_id = b.id AND br.status = 'no_show')`,
          [hash(device)],
        )
      ).rows.map((r) => r.id);

    it('chỗ giữ hết 10 phút: giữ lại bằng cọc cũ, cọc chuyển sang chỗ mới, có dấu vết', async () => {
      const device = await blocked();
      const first = await held(device, 'fake-ok-het-han');
      expect(await owner('fake-ok-het-han')).toEqual([
        { id: first, status: 'held', amount: 50000 },
      ]);
      await expire(first);

      const second = await held(device, 'fake-ok-het-han');
      expect(second).not.toBe(first);
      expect(await statusOf(first)).toBe('expired');
      expect(await owner('fake-ok-het-han')).toEqual([
        { id: second, status: 'held', amount: 50000 },
      ]);
      expect(await moves()).toEqual([{ from: first, to: second }]);
      await confirm(device, second).expect(200);
    });

    it('đổi ngày khi chỗ còn giữ: nhả chỗ cũ, cọc theo chỗ mới; đã xác nhận hay đã huỷ thì không dùng lại', async () => {
      const device = await blocked();
      const first = await held(device, 'fake-ok-doi-ngay');
      const second = await held(device, 'fake-ok-doi-ngay', {
        startsAt: time(6),
        endsAt: time(8),
      });
      expect(await statusOf(first)).toBe('expired');
      expect(await live(device)).toEqual([second]);
      expect(await owner('fake-ok-doi-ngay')).toMatchObject([{ id: second }]);

      // Đã xác nhận: cọc thuộc đơn này, chỗ giữ khác phải cọc lại; đơn không bị đụng tới.
      await confirm(device, second).expect(200);
      await needsDeposit(withProof(device, 'fake-ok-doi-ngay'));
      expect(await owner('fake-ok-doi-ngay')).toMatchObject([
        { id: second, status: 'confirmed' },
      ]);
      // Huỷ đơn cũng không mở lại cọc: cọc chỉ được đánh dấu cần hoàn, không dùng lại.
      await cancel(device, second).expect(200);
      await needsDeposit(withProof(device, 'fake-ok-doi-ngay'));
      expect(await moves()).toEqual([{ from: first, to: second }]);
    });

    it('máy khác hoặc khách sạn khác không dùng lại được; chỗ cũ còn nguyên', async () => {
      const device = await blocked();
      const first = await held(device, 'fake-ok-cua-may');

      await needsDeposit(withProof(await blocked(), 'fake-ok-cua-may'));
      // Khách sạn khác: transaction huỷ cả, chỗ đang giữ ở khách sạn cũ không bị nhả.
      await needsDeposit(
        withProof(device, 'fake-ok-cua-may', {
          hotelId: other.id,
          roomTypeId: other.standard,
        }),
      );
      expect(await statusOf(first)).toBe('held');
      await expire(first);
      await needsDeposit(
        withProof(device, 'fake-ok-cua-may', {
          hotelId: other.id,
          roomTypeId: other.standard,
        }),
      );
      expect(await owner('fake-ok-cua-may')).toMatchObject([{ id: first }]);
      expect(await moves()).toEqual([]);
    });

    it('cọc tiêu lúc số tiền thấp hơn số đang yêu cầu, hoặc dòng cũ không có số tiền: không dùng lại', async () => {
      const device = await blocked();
      const first = await held(device, 'fake-ok-it-tien');
      await pool.query(
        'UPDATE guest_verifications SET amount_vnd = 49999 WHERE booking_id = $1',
        [first],
      );
      await release(device, first).expect(204);
      await needsDeposit(withProof(device, 'fake-ok-it-tien'));

      await pool.query(
        'UPDATE guest_verifications SET amount_vnd = NULL WHERE booking_id = $1',
        [first],
      );
      await needsDeposit(withProof(device, 'fake-ok-it-tien'));
      await pool.query(
        'UPDATE guest_verifications SET amount_vnd = 50000 WHERE booking_id = $1',
        [first],
      );
      // Khách tự nhả chỗ rồi giữ lại cũng dùng lại được.
      await held(device, 'fake-ok-it-tien');
    });

    it('gửi cùng lúc nhiều chỗ bằng một cọc: lúc nào cũng chỉ một chỗ còn sống gắn cọc', async () => {
      const device = await blocked();
      const first = await held(device, 'fake-ok-cung-luc');
      await expire(first);
      const responses = await Promise.all(
        [0, 2, 4, 6].map((start) =>
          withProof(device, 'fake-ok-cung-luc', {
            startsAt: time(start),
            endsAt: time(start + 2),
          }),
        ),
      );
      for (const response of responses) {
        expect([201, 403]).toContain(response.status);
      }
      const alive = await live(device);
      expect(alive).toHaveLength(1);
      expect(await owner('fake-ok-cung-luc')).toEqual([
        { id: alive[0], status: 'held', amount: 50000 },
      ]);
      // Mỗi lần chuyển đi từ đúng chỗ đang gắn cọc: chuỗi liền, không rẽ nhánh. Lần theo
      // from -> to thay vì xếp theo created_at: created_at = now() là lúc transaction BẮT
      // ĐẦU, request đến trước nhưng chờ khoá của máy lâu hơn có thể chuyển cọc sau.
      const chain = await moves();
      const next = new Map(chain.map((move) => [move.from, move.to]));
      expect(next.size).toBe(chain.length); // không chỗ nào chuyển cọc đi hai lần
      const visited = new Set<string>();
      let at = first;
      for (let to = next.get(at); to !== undefined; to = next.get(at)) {
        expect(visited.has(at)).toBe(false); // không vòng
        visited.add(at);
        at = to;
      }
      expect(visited.size).toBe(chain.length); // đi qua hết mọi lần chuyển, từ chỗ đầu
      expect(at).toBe(alive[0]); // dừng đúng ở chỗ còn sống
    });

    // Chủ dự án chốt: khách sạn huỷ chỗ thì hoàn đủ cọc; khách tự huỷ thì theo hạn huỷ.
    // Chỉ đánh dấu cần hoàn, không hoàn tiền thật.
    describe('đánh dấu cọc cần hoàn khi huỷ', () => {
      let staffToken: string;
      beforeAll(async () => {
        const password = 'mat-khau-coc-1';
        const hashed = await app
          .get(PasswordHasher, { strict: false })
          .hash(password);
        await pool.query(
          `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
           VALUES ($1, 'LTCOC', 'Le Tan Coc', 'receptionist', $2, false)`,
          [hotel.id, hashed],
        );
        const response = await send('post', '/auth/login', undefined, {
          hotelCode: 'KSA',
          staffCode: 'LTCOC',
          password,
        }).expect(200);
        staffToken = (response.body as { token: string }).token;
      });

      const desk = (path: string) =>
        send('post', path).set('Authorization', `Bearer ${staffToken}`);
      /** Đánh dấu hoàn của bằng chứng; `undefined` nếu chưa tiêu. */
      const refund = async (proof: string) =>
        (
          await pool.query<{
            reason: string | null;
            amount: number | null;
            marked: boolean;
          }>(
            `SELECT refund_reason AS reason, amount_vnd AS amount,
               refund_marked_at IS NOT NULL AS marked
             FROM guest_verifications WHERE reference_hash = $1`,
            [createHash('sha256').update(proof).digest()],
          )
        ).rows[0];

      it('khách tự huỷ trong hạn: cọc cần hoàn đủ, lý do guest_cancelled; không dùng lại', async () => {
        const device = await blocked();
        const id = await held(device, 'fake-ok-khach-huy');
        await confirm(device, id).expect(200);
        expect(await refund('fake-ok-khach-huy')).toEqual({
          reason: null,
          amount: 50000,
          marked: false,
        });
        await cancel(device, id).expect(200);
        expect(await refund('fake-ok-khach-huy')).toEqual({
          reason: 'guest_cancelled',
          amount: 50000,
          marked: true,
        });
        // Gọi lại: không đổi gì. Quầy huỷ lại đơn đã huỷ cũng không đổi lý do.
        await cancel(device, id).expect(200);
        await desk(`/bookings/${id}/cancel`).expect(200);
        expect(await refund('fake-ok-khach-huy')).toMatchObject({
          reason: 'guest_cancelled',
        });
        await needsDeposit(withProof(device, 'fake-ok-khach-huy'));
        expect(await owner('fake-ok-khach-huy')).toMatchObject([{ id }]);
      });

      it('quá hạn huỷ (đã qua giờ ra) thì khách không huỷ được, không đánh dấu', async () => {
        const device = await blocked();
        const id = await held(device, 'fake-ok-qua-han');
        await confirm(device, id).expect(200);
        await pool.query(
          `UPDATE booking_rooms SET starts_at = now() - interval '3 hours',
             ends_at = now() - interval '1 hour' WHERE booking_id = $1`,
          [id],
        );
        expect(code(await cancel(device, id).expect(409))).toBe(
          'not_cancellable',
        );
        expect(await refund('fake-ok-qua-han')).toMatchObject({
          reason: null,
        });
      });

      it('khách sạn huỷ đơn đã xác nhận: cọc cần hoàn đủ, lý do hotel_cancelled', async () => {
        const device = await blocked();
        const id = await held(device, 'fake-ok-ks-huy');
        await confirm(device, id).expect(200);
        await desk(`/bookings/${id}/cancel`).expect(200);
        expect(await refund('fake-ok-ks-huy')).toEqual({
          reason: 'hotel_cancelled',
          amount: 50000,
          marked: true,
        });
        await needsDeposit(withProof(device, 'fake-ok-ks-huy'));
      });

      it('quầy bỏ chỗ khách đang giữ bằng cọc: cần hoàn, cọc không dùng lại cho chỗ khác', async () => {
        const device = await blocked();
        const id = await held(device, 'fake-ok-ks-bo-giu');
        await desk(`/bookings/${id}/release-hold`).expect(200);
        expect(await statusOf(id)).toBe('cancelled');
        expect(await refund('fake-ok-ks-bo-giu')).toMatchObject({
          reason: 'hotel_cancelled',
        });
        await needsDeposit(
          withProof(device, 'fake-ok-ks-bo-giu', { endsAt: time(2) }),
        );
        expect(await moves()).toEqual([]);
      });

      it.each(['cancel', 'release-hold'])(
        'quầy %s chỗ giữ đã quá hạn mà chưa dọn: thành expired, không đánh dấu, cọc vẫn dùng lại được',
        async (action) => {
          const device = await blocked();
          const proof = `fake-ok-qua-han-chua-don-${action}`;
          const id = await held(device, proof);
          await expire(id);
          expect(await statusOf(id)).toBe('held');
          const response = await desk(`/bookings/${id}/${action}`).expect(200);
          expect(response.body).toEqual({ bookingId: id, status: 'expired' });
          expect(await refund(proof)).toMatchObject({ reason: null });
          // Gọi lại: không đổi gì.
          await desk(`/bookings/${id}/${action}`).expect(200);
          const next = await held(device, proof, { endsAt: time(2) });
          expect(await owner(proof)).toEqual([
            { id: next, status: 'held', amount: 50000 },
          ]);
          expect(await moves()).toEqual([{ from: id, to: next }]);
        },
      );

      it('chỗ giữ hết hạn hoặc khách tự nhả: không đánh dấu, cọc vẫn chờ dùng lại', async () => {
        const device = await blocked();
        const first = await held(device, 'fake-ok-nha');
        await release(device, first).expect(204);
        expect(await refund('fake-ok-nha')).toMatchObject({ reason: null });
        const second = await held(device, 'fake-ok-nha');
        await expire(second);
        await held(device, 'fake-ok-nha', { endsAt: time(2) });
        expect(await refund('fake-ok-nha')).toMatchObject({ reason: null });
      });

      it('đơn có lượt bị chốt không đến: quầy huỷ sau đó cũng không đánh dấu (chưa chốt quy tắc)', async () => {
        const device = await blocked();
        const id = await held(device, 'fake-ok-khong-den');
        await confirm(device, id).expect(200);
        await pool.query(
          `UPDATE booking_rooms SET status = 'no_show' WHERE booking_id = $1`,
          [id],
        );
        await desk(`/bookings/${id}/cancel`).expect(200);
        expect(await statusOf(id)).toBe('cancelled');
        expect(await refund('fake-ok-khong-den')).toMatchObject({
          reason: null,
        });
      });

      it('database chặn đánh dấu hoàn cho dòng không có số tiền (OTP)', async () => {
        const device = await blocked();
        const id = await held(device, 'fake-ok-otp-gia');
        await pool.query(
          'UPDATE guest_verifications SET amount_vnd = NULL WHERE booking_id = $1',
          [id],
        );
        await expect(
          pool.query(
            `UPDATE guest_verifications
             SET refund_reason = 'hotel_cancelled', refund_marked_at = now()
             WHERE booking_id = $1`,
            [id],
          ),
        ).rejects.toMatchObject({
          constraint: 'guest_verifications_refund_deposit_only',
        });
        // Quầy huỷ: không lỗi, chỉ không đánh dấu.
        await desk(`/bookings/${id}/cancel`).expect(200);
        expect(await refund('fake-ok-otp-gia')).toMatchObject({
          reason: null,
        });
      });
    });
  });
});
