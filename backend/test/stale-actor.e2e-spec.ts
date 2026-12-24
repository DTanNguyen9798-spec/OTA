// Yêu cầu đã qua cửa kiểm quyền mà người gửi bị khoá, hạ vai trò trong lúc chờ khoá: bị từ
// chối và không ghi gì (`lockActor`). Kèm thứ tự khoá để không deadlock.
import { randomBytes, randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { FIELD_KEYS_ENV } from '../src/crypto/field-crypto.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const KEYS = `1:${randomBytes(32).toString('base64')}`;
/** Cố định thứ tự id: Chủ khoá dòng mình trước rồi mới chờ dòng Lễ tân. */
const IDS = {
  CHU: '00000000-0000-4000-8000-000000000001',
  QL: '00000000-0000-4000-8000-000000000002',
  LT: '00000000-0000-4000-8000-000000000003',
};
type Who = keyof typeof IDS;

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotel: string;
let stayId: string;
let bookingId: string;
let roomTypeId: string;
let roomId: string;
const tokens = {} as Record<Who, string>;

const send = (
  who: Who,
  method: 'post' | 'put' | 'patch' | 'delete',
  path: string,
  body?: object,
) => {
  const req = request(app.getHttpServer())
    [method](path)
    .set('Authorization', `Bearer ${tokens[who]}`);
  // `.then` để gửi đi ngay, không đợi tới lúc await.
  return (body ? req.send(body) : req).then((r) => r);
};

const waitBlockedBy = (pid: number, count = 1) =>
  vi.waitFor(
    async () => {
      const { rows } = await pool.query(
        'SELECT 1 FROM pg_stat_activity WHERE $1 = ANY(pg_blocking_pids(pid))',
        [pid],
      );
      expect(rows).toHaveLength(count);
    },
    { timeout: 3_000, interval: 20 },
  );

const pidOf = async (client: pg.PoolClient) =>
  (await client.query<{ pid: number }>('SELECT pg_backend_pid() AS pid'))
    .rows[0].pid;

/** Mọi dữ liệu các route dưới đây có thể ghi. */
async function snapshot() {
  const { rows } = await pool.query(
    `SELECT
       (SELECT to_jsonb(h) FROM hotels h WHERE id = $1) AS hotel,
       (SELECT jsonb_agg(r) FROM room_type_rates r) AS rates,
       (SELECT jsonb_agg(r ORDER BY r.id) FROM room_rate_rules r) AS rules,
       (SELECT jsonb_agg(t) FROM hotel_channel_thresholds t) AS thresholds,
       (SELECT jsonb_agg(l) FROM room_locks l) AS locks,
       (SELECT jsonb_agg(c ORDER BY c.id) FROM room_sale_caps c) AS caps,
       (SELECT jsonb_agg(d ORDER BY d.id) FROM stay_declarations d) AS declarations,
       (SELECT jsonb_agg(b ORDER BY b.id) FROM bookings b) AS bookings,
       (SELECT jsonb_agg(p ORDER BY p.id) FROM payments p) AS payments,
       (SELECT jsonb_agg(g ORDER BY g.id) FROM stay_guests g) AS guests,
       (SELECT jsonb_agg(c ORDER BY c.id) FROM alert_contacts c) AS contacts,
       (SELECT jsonb_agg(s) FROM hotel_alert_settings s) AS settings,
       (SELECT jsonb_agg(n) FROM hotel_non_refundable_channels n) AS channels,
       (SELECT count(*) FROM audit_log) AS audit`,
    [hotel],
  );
  return rows[0] as unknown;
}

/** Chủ sửa `who` (chưa COMMIT), `run` gửi yêu cầu và phải chờ, rồi mới COMMIT. */
async function race(who: Who, change: string, run: () => Promise<unknown>) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    await client.query('SELECT 1 FROM staff WHERE id = $1 FOR NO KEY UPDATE', [
      IDS[who],
    ]);
    await client.query(change, [IDS[who]]);
    const pending = run();
    await waitBlockedBy(await pidOf(client));
    await client.query('COMMIT');
    return (await pending) as request.Response;
  } finally {
    await client.query('ROLLBACK');
    client.release();
  }
}

async function booking() {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, status)
     VALUES ($1, 'zalo', 'confirmed') RETURNING id`,
    [hotel],
  );
  return rows[0].id;
}

const price = (listPriceVnd: number) => ({
  listPriceVnd,
  hotelDiscountVnd: null,
  channelDiscountVnd: null,
});
const payment = (amountVnd = 100_000) => ({
  requestId: randomUUID(),
  kind: 'booking',
  method: 'cash',
  amountVnd,
});
const addGuest = async () =>
  (
    (
      await send('QL', 'post', `/booking-rooms/${stayId}/guests`, {
        fullName: 'Khach Thu',
      })
    ).body as { id: string }
  ).id;
const RATE = {
  hourFirstHours: 2,
  hourFirstVnd: 150_000,
  hourExtraVnd: 50_000,
  nightVnd: 300_000,
  dayVnd: 450_000,
};
const putRate = () =>
  send('QL', 'put', `/hotel/room-rates/${roomTypeId}`, RATE);
const dropRate = () => send('QL', 'delete', `/hotel/room-rates/${roomTypeId}`);
const rateRule = (name: string) => ({
  ...RATE,
  roomTypeId,
  name,
  dateFrom: null,
  dateTo: null,
  weekdays: [6, 7],
  timeFrom: null,
  timeTo: null,
});
const addRule = async () =>
  (
    (await send('QL', 'post', '/hotel/rate-rules', rateRule('Cuoi tuan')))
      .body as { id: string }
  ).id;
/** Cột số của khách sạn, để gửi giá trị khác hiện tại. */
const hotelNumber = async (column: string) =>
  (
    await pool.query<{ n: number }>(
      `SELECT ${column} AS n FROM hotels WHERE id = $1`,
      [hotel],
    )
  ).rows[0].n;
const lockRoom = () => send('QL', 'put', `/room-locks/${roomId}`);
const unlockRoom = () => send('QL', 'delete', `/room-locks/${roomId}`);
const addContact = () =>
  send('CHU', 'post', '/alert-contacts', {
    label: 'Quầy',
    phone: '0901234567',
  });

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  process.env[FIELD_KEYS_ENV] = KEYS;
  const hasher = new PasswordHasher({ logN: 10 });
  const passwordHash = await hasher.hash(PASSWORD);
  hotel = (
    await pool.query<{ id: string }>(
      `INSERT INTO hotels (name, code) VALUES ('A', 'KSA') RETURNING id`,
    )
  ).rows[0].id;
  await pool.query(
    `INSERT INTO staff (id, hotel_id, code, display_name, role, password_hash, must_change_password)
     SELECT id::uuid, $1, c, c, r, $2, false FROM (VALUES
       ('${IDS.CHU}', 'CHU', 'owner'), ('${IDS.QL}', 'QL', 'manager'),
       ('${IDS.LT}', 'LT', 'receptionist')) AS t (id, c, r)`,
    [hotel, passwordHash],
  );
  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();
  for (const who of Object.keys(IDS) as Who[]) {
    const response = await request(app.getHttpServer())
      .post('/auth/login')
      .send({ hotelCode: 'KSA', staffCode: who, password: PASSWORD })
      .expect(200);
    tokens[who] = (response.body as { token: string }).token;
  }
  bookingId = await booking();
  const { rows } = await pool.query<{ id: string; room: string }>(
    `WITH t AS (INSERT INTO room_types (hotel_id, code, name)
       VALUES ($1, 'STANDARD', 'Standard') RETURNING id),
     r AS (INSERT INTO rooms (hotel_id, room_type_id, code)
       SELECT $1, id, '101' FROM t RETURNING id)
     SELECT t.id, r.id AS room FROM t, r`,
    [hotel],
  );
  roomTypeId = rows[0].id;
  roomId = rows[0].room;
  stayId = (
    await pool.query<{ id: string }>(
      `INSERT INTO booking_rooms
         (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
       VALUES ($1, $2, $3, 'hour', date_trunc('hour', now()) + interval '1 day',
         date_trunc('hour', now()) + interval '1 day 2 hours') RETURNING id`,
      [hotel, bookingId, rows[0].id],
    )
  ).rows[0].id;
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
  delete process.env[FIELD_KEYS_ENV];
});

afterEach(async () => {
  await pool.query(
    `UPDATE staff SET is_active = true, role = CASE code
       WHEN 'CHU' THEN 'owner' WHEN 'QL' THEN 'manager' ELSE 'receptionist' END`,
  );
  await pool.query('UPDATE staff_sessions SET revoked_at = NULL');
  await pool.query('DELETE FROM alert_contacts');
});

type Send = () => Promise<request.Response>;
/** Chuẩn bị dữ liệu rồi trả lệnh gửi. */
const cases: [string, Who, () => Promise<Send>][] = [
  [
    'đổi ẩn danh',
    'QL',
    async () => {
      const { rows } = await pool.query<{ on: boolean }>(
        'SELECT guest_anonymous AS on FROM hotels WHERE id = $1',
        [hotel],
      );
      return () =>
        send('QL', 'patch', '/hotel/guest-privacy', { anonymous: !rows[0].on });
    },
  ],
  [
    'sửa giá',
    'QL',
    async () => {
      const id = await booking();
      return () => send('QL', 'put', `/bookings/${id}/price`, price(500_000));
    },
  ],
  [
    'ghi thu',
    'QL',
    async () => {
      const id = await booking();
      return () => send('QL', 'post', `/bookings/${id}/payments`, payment());
    },
  ],
  [
    'sửa khoản',
    'QL',
    async () => {
      const id = await booking();
      const paid = await send(
        'QL',
        'post',
        `/bookings/${id}/payments`,
        payment(),
      );
      return () =>
        send('QL', 'post', `/bookings/${id}/payments/corrections`, {
          requestId: randomUUID(),
          correctsId: (paid.body as { id: string }).id,
          method: 'cash',
          amountVnd: 1_000,
        });
    },
  ],
  [
    'thêm hồ sơ',
    'QL',
    () =>
      Promise.resolve(() =>
        send('QL', 'post', `/booking-rooms/${stayId}/guests`, {
          fullName: 'Khach Moi',
        }),
      ),
  ],
  [
    'sửa hồ sơ',
    'QL',
    async () => {
      const id = await addGuest();
      return () =>
        send('QL', 'put', `/stay-guests/${id}`, { fullName: 'Ten Khac' });
    },
  ],
  [
    'xoá hồ sơ',
    'CHU',
    async () => {
      const id = await addGuest();
      return () => send('CHU', 'delete', `/stay-guests/${id}`);
    },
  ],
  ['thêm số nhận tin', 'CHU', () => Promise.resolve(addContact)],
  [
    'xoá số nhận tin',
    'CHU',
    async () => {
      const { id } = (await addContact()).body as { id: string };
      return () => send('CHU', 'delete', `/alert-contacts/${id}`);
    },
  ],
  [
    'cài đặt báo lại',
    'QL',
    async () => {
      const { rows } = await pool.query<{ n: number }>(
        `SELECT coalesce(max(daily_limit), 0) + 1 AS n FROM hotel_alert_settings`,
      );
      return () =>
        send('QL', 'patch', '/hotel/alert-settings', { dailyLimit: rows[0].n });
    },
  ],
  [
    'kênh không hoàn tiền',
    'CHU',
    async () => {
      const { rows } = await pool.query<{ on: boolean }>(
        `SELECT non_refundable_allowed($1, 'zalo') AS on`,
        [hotel],
      );
      return () =>
        send('CHU', 'put', '/hotel/non-refundable-channels/zalo', {
          enabled: !rows[0].on,
        });
    },
  ],
  [
    'đánh dấu đã khai',
    'QL',
    async () => {
      const { rows } = await pool.query<{ id: string }>(
        `INSERT INTO booking_rooms
           (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
         VALUES ($1, $2, $3, 'hour', now(), now() + interval '2 hours') RETURNING id`,
        [hotel, await booking(), roomTypeId],
      );
      const path = `/booking-rooms/${rows[0].id}`;
      const checkIn = await send('QL', 'post', `${path}/check-in`, { roomId });
      expect(checkIn.status).toBe(200);
      const guest = await send('QL', 'post', `${path}/guests`, {
        fullName: 'Khach Khai',
      });
      const { id } = guest.body as { id: string };
      return () => send('QL', 'post', `/stay-guests/${id}/declaration`);
    },
  ],
  [
    'đặt giá hạng phòng',
    'QL',
    async () => {
      await dropRate();
      return putRate;
    },
  ],
  [
    'xoá giá hạng phòng',
    'QL',
    async () => {
      await putRate();
      return dropRate;
    },
  ],
  [
    'thêm giá riêng',
    'QL',
    () =>
      Promise.resolve(() =>
        send('QL', 'post', '/hotel/rate-rules', rateRule('Them')),
      ),
  ],
  [
    'sửa giá riêng',
    'QL',
    async () => {
      const id = await addRule();
      return () =>
        send('QL', 'put', `/hotel/rate-rules/${id}`, rateRule('Ten khac'));
    },
  ],
  [
    'xoá giá riêng',
    'QL',
    async () => {
      const id = await addRule();
      return () => send('QL', 'delete', `/hotel/rate-rules/${id}`);
    },
  ],
  [
    'quy tắc nhận khách',
    'QL',
    async () => {
      const bookableDays = (await hotelNumber('guest_bookable_days')) - 1;
      return () =>
        send('QL', 'patch', '/hotel/booking-rules', { bookableDays });
    },
  ],
  [
    'phút dọn phòng',
    'QL',
    async () => {
      const cleaningMinutes = (await hotelNumber('cleaning_minutes')) + 1;
      return () => send('QL', 'patch', '/hotel/cleaning', { cleaningMinutes });
    },
  ],
  [
    'ngưỡng đóng kênh',
    'QL',
    async () => {
      const { rows } = await pool.query<{ n: number }>(
        `SELECT coalesce(max(threshold), 0) + 1 AS n FROM hotel_channel_thresholds`,
      );
      return () =>
        send('QL', 'put', '/hotel/channel-thresholds/g2j', {
          threshold: rows[0].n,
        });
    },
  ],
  [
    'gán khu vực',
    'CHU',
    async () => {
      const { rows } = await pool.query<{ id: string }>(
        `INSERT INTO areas (name) VALUES ('Quan 1') RETURNING id`,
      );
      return () => send('CHU', 'put', '/hotel/area', { areaId: rows[0].id });
    },
  ],
  [
    'gỡ khu vực',
    'CHU',
    async () => {
      await pool.query(
        `WITH a AS (INSERT INTO areas (name) VALUES ('Quan 2') RETURNING id)
         UPDATE hotels SET area_id = a.id FROM a WHERE hotels.id = $1`,
        [hotel],
      );
      return () => send('CHU', 'delete', '/hotel/area');
    },
  ],
  [
    // Ghi nhật ký tra trong cùng transaction.
    'tra khách cũ',
    'QL',
    () =>
      Promise.resolve(() =>
        send('QL', 'post', '/guest-lookup', { query: '079090001234' }),
      ),
  ],
  [
    'khoá tạm phòng',
    'QL',
    async () => {
      await unlockRoom();
      return lockRoom;
    },
  ],
  [
    'mở khoá phòng',
    'QL',
    async () => {
      await lockRoom();
      return unlockRoom;
    },
  ],
  [
    'số phòng mở bán',
    'QL',
    () =>
      Promise.resolve(() =>
        send('QL', 'post', '/sale-caps', {
          roomTypeId,
          rooms: 1,
          startsAt: new Date().toISOString(),
          endsAt: new Date(Date.now() + 86_400_000).toISOString(),
        }),
      ),
  ],
];

describe('đổi quyền trong lúc yêu cầu đang chờ khoá', () => {
  it.each(cases)(
    '%s: phiên bị thu hồi 401, bị hạ vai trò 403, đều không ghi gì',
    async (_name, who, prepare) => {
      const run = await prepare();
      const before = await snapshot();
      for (const [change, restore, status] of [
        [
          'UPDATE staff_sessions SET revoked_at = now() WHERE staff_id = $1',
          'UPDATE staff_sessions SET revoked_at = NULL WHERE staff_id = $1',
          401,
        ],
        [
          'UPDATE staff SET is_active = false WHERE id = $1',
          'UPDATE staff SET is_active = true WHERE id = $1',
          401,
        ],
        [
          `UPDATE staff SET role = 'accountant' WHERE id = $1`,
          `UPDATE staff SET role = '${who === 'CHU' ? 'owner' : 'manager'}' WHERE id = $1`,
          403,
        ],
      ] as const) {
        expect((await race(who, change, run)).status).toBe(status);
        expect(await snapshot()).toEqual(before);
        await pool.query(restore, [IDS[who]]);
      }
      // Còn quyền thì đúng lệnh đó vẫn chạy và có ghi.
      expect([200, 201, 204]).toContain((await run()).status);
      expect(await snapshot()).not.toEqual(before);
    },
  );

  it('Quản lý bị hạ xuống Lễ tân: không sửa được giá đơn đã thu', async () => {
    const id = await booking();
    await send('QL', 'post', `/bookings/${id}/payments`, payment());
    const before = await snapshot();
    const response = await race(
      'QL',
      `UPDATE staff SET role = 'receptionist' WHERE id = $1`,
      () => send('QL', 'put', `/bookings/${id}/price`, price(1)),
    );
    expect(response.status).toBe(403);
    expect(response.body).toMatchObject({ errorCode: 'price_locked' });
    expect(await snapshot()).toEqual(before);
  });
});

describe('xem hồ sơ khách cũ', () => {
  it('Quản lý bị hạ xuống Lễ tân, bị thu hồi phiên trong lúc chờ: không xem được, không ghi nhật ký xem', async () => {
    // Phòng riêng: phòng 101 đang có khách của ca khác.
    const { rows: rooms } = await pool.query<{ id: string }>(
      `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, '109') RETURNING id`,
      [hotel, roomTypeId],
    );
    const { rows: stays } = await pool.query<{ id: string }>(
      `INSERT INTO booking_rooms
         (hotel_id, booking_id, room_type_id, stay_type, starts_at, ends_at)
       VALUES ($1, $2, $3, 'hour', date_trunc('hour', now()) - interval '1 day',
         date_trunc('hour', now()) - interval '22 hours') RETURNING id`,
      [hotel, await booking(), roomTypeId],
    );
    const stay = stays[0].id;
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_in', room_id = $2,
         checked_in_at = starts_at WHERE id = $1`,
      [stay, rooms[0].id],
    );
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = ends_at
       WHERE id = $1`,
      [stay],
    );
    const { rows: guests } = await pool.query<{ id: string }>(
      `INSERT INTO stay_guests (hotel_id, booking_room_id, full_name, created_by, updated_by)
       VALUES ($1, $2, 'Khach Cu', $3, $3) RETURNING id`,
      [hotel, stay, IDS.QL],
    );
    const guest = guests[0].id;
    // Các ca trên có bật tắt ẩn danh; ca này cần khách cũ còn hiện.
    await pool.query(
      'UPDATE hotels SET guest_anonymous = false WHERE id = $1',
      [hotel],
    );
    const before = await snapshot();
    const get = (path: string) => () =>
      request(app.getHttpServer())
        .get(path)
        .set('Authorization', `Bearer ${tokens.QL}`)
        .then((r) => r);
    const view = get(`/stay-guests/${guest}`);
    const list = get(`/booking-rooms/${stay}/guests`);
    for (const run of [view, list]) {
      for (const [change, restore, status] of [
        [
          `UPDATE staff SET role = 'receptionist' WHERE id = $1`,
          `UPDATE staff SET role = 'manager' WHERE id = $1`,
          403,
        ],
        [
          'UPDATE staff_sessions SET revoked_at = now() WHERE staff_id = $1',
          'UPDATE staff_sessions SET revoked_at = NULL WHERE staff_id = $1',
          401,
        ],
      ] as const) {
        expect((await race('QL', change, run)).status).toBe(status);
        await pool.query(restore, [IDS.QL]);
      }
    }
    expect(await snapshot()).toEqual(before);
    expect((await view()).status).toBe(200);
    expect((await list()).status).toBe(200);
  });
});

describe('thứ tự khoá', () => {
  it('hai việc của cùng một người không chờ nhau', async () => {
    const [one, two] = [await booking(), await booking()];
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query('SELECT 1 FROM bookings WHERE id = $1 FOR UPDATE', [
        one,
      ]);
      const waiting = send('LT', 'put', `/bookings/${one}/price`, price(1));
      await waitBlockedBy(await pidOf(client));
      // Việc trên đang giữ dòng nhân viên và chờ booking; việc này vẫn xong ngay.
      const other = await send('LT', 'put', `/bookings/${two}/price`, price(2));
      expect(other.status).toBe(200);
      await client.query('COMMIT');
      expect((await waiting).status).toBe(200);
    } finally {
      await client.query('ROLLBACK');
      client.release();
    }
  });

  it('Chủ sửa Lễ tân đang ghi tiền trong lúc một thao tác đơn của Chủ còn dở: không deadlock', async () => {
    const id = await booking();
    const client = await pool.connect();
    try {
      // Thao tác đơn của Chủ: giữ booking, chưa ghi nhật ký.
      await client.query('BEGIN');
      await client.query('SELECT 1 FROM bookings WHERE id = $1 FOR UPDATE', [
        id,
      ]);
      const pid = await pidOf(client);
      const paying = send('LT', 'post', `/bookings/${id}/payments`, payment());
      await waitBlockedBy(pid);
      const { rows } = await pool.query<{ pid: number }>(
        'SELECT pid FROM pg_stat_activity WHERE $1 = ANY(pg_blocking_pids(pid))',
        [pid],
      );
      // Chủ giữ dòng của mình rồi chờ dòng Lễ tân.
      const demoting = send('CHU', 'patch', `/staff/${IDS.LT}`, {
        isActive: false,
      });
      await waitBlockedBy(rows[0].pid);
      // Nhật ký trỏ khoá ngoại tới dòng Chủ: không được chờ.
      await client.query(`SET LOCAL lock_timeout = '2s'`);
      await client.query(
        `INSERT INTO audit_log (hotel_id, actor_id, action) VALUES ($1, $2, 'test.audit')`,
        [hotel, IDS.CHU],
      );
      await client.query('COMMIT');
      expect((await paying).status).toBe(201);
      expect((await demoting).status).toBe(200);
    } finally {
      await client.query('ROLLBACK');
      client.release();
    }
  });
});
