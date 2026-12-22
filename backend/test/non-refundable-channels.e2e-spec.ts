import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const PATH = '/hotel/non-refundable-channels';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
const tokens: Partial<Record<string, string>> = {};
const ids: Partial<Record<string, string>> = {};

interface Setting {
  code: string;
  name: string;
  isActive: boolean;
  enabled: boolean;
}

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });
const settings = async (who = 'CHU') =>
  (await http().get(PATH).set(auth(who)).expect(200)).body as Setting[];
const enabledOf = async (code: string, who = 'CHU') =>
  (await settings(who)).find((c) => c.code === code)?.enabled;
const put = (who: string, code: string, body: object) =>
  http().put(`${PATH}/${code}`).set(auth(who)).send(body);
const mark = (who: string, id: string, nonRefundable: boolean) =>
  http()
    .put(`/bookings/${id}/non-refundable`)
    .set(auth(who))
    .send({ nonRefundable });
const allowedAtDesk = async (code: string, who = 'LT') =>
  (
    (await http().get('/channels').set(auth(who)).expect(200)).body as {
      code: string;
      nonRefundableAllowed: boolean;
    }[]
  ).find((c) => c.code === code)?.nonRefundableAllowed;

async function booking(channel = 'g2j', nonRefundable = false, hotel = hotelA) {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, status, confirmed_at, non_refundable)
     VALUES ($1, $2, 'confirmed', now(), $3) RETURNING id`,
    [hotel, channel, nonRefundable],
  );
  return rows[0].id;
}
const flag = async (id: string) =>
  (
    await pool.query<{ f: boolean }>(
      'SELECT non_refundable AS f FROM bookings WHERE id = $1',
      [id],
    )
  ).rows[0].f;
const audits = async (action: string) =>
  (
    await pool.query<{ actor_id: string; target_id: string; details: object }>(
      `SELECT actor_id, target_id, details FROM audit_log
       WHERE hotel_id = $1 AND action = $2 ORDER BY id`,
      [hotelA, action],
    )
  ).rows;
const REJECTED = { constraint: 'bookings_non_refundable_channel' };

/** Chờ tới khi có phiên đang đợi khoá tư vấn trong database của test. */
async function waitForAdvisoryWaiter() {
  for (let i = 0; i < 100; i++) {
    const { rows } = await pool.query<{ n: number }>(
      `SELECT count(*)::int AS n FROM pg_locks l
       JOIN pg_database d ON d.oid = l.database
       WHERE d.datname = current_database() AND l.locktype = 'advisory'
         AND NOT l.granted`,
    );
    if (rows[0].n > 0) return;
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
  throw new Error('khong co phien nao cho khoa');
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hasher = new PasswordHasher({ logN: 10 });
  const passwordHash = await hasher.hash(PASSWORD);
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA'), ('B', 'KSB') RETURNING id`,
  );
  [hotelA, hotelB] = rows.map((r) => r.id);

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

  for (const [code, hotelId, hotelCode, role] of [
    ['CHU', hotelA, 'KSA', 'owner'],
    ['QL', hotelA, 'KSA', 'manager'],
    ['LT', hotelA, 'KSA', 'receptionist'],
    ['KT', hotelA, 'KSA', 'accountant'],
    ['CHUB', hotelB, 'KSB', 'owner'],
  ]) {
    const { rows: added } = await pool.query<{ id: string }>(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false) RETURNING id`,
      [hotelId, code, role, passwordHash],
    );
    ids[code] = added[0].id;
    const response = await http()
      .post('/auth/login')
      .send({ hotelCode, staffCode: code, password: PASSWORD })
      .expect(200);
    tokens[code] = (response.body as { token: string }).token;
  }
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  await pool.query('DELETE FROM hotel_non_refundable_channels');
});

describe('cài đặt kênh không hoàn tiền', () => {
  it('mặc định bật mọi kênh trừ direct, walk_in; kênh thêm sau cũng bật', async () => {
    await pool.query(
      `INSERT INTO channels (code, name) VALUES ('kenh_moi', 'Kênh mới')`,
    );
    const list = await settings();
    const { rows } = await pool.query<{ code: string }>(
      `SELECT code FROM channels WHERE code NOT IN ('direct', 'walk_in')`,
    );
    expect(list.map((c) => c.code).sort()).toEqual(
      rows.map((r) => r.code).sort(),
    );
    expect(list.every((c) => c.enabled)).toBe(true);
    expect(list.map((c) => c.code)).toContain('kenh_moi');
    expect(await allowedAtDesk('kenh_moi')).toBe(true);
    expect(await allowedAtDesk('direct')).toBe(false);
    expect(await allowedAtDesk('walk_in')).toBe(false);
  });

  it('chủ tắt, bật; chỉ khách sạn mình; có nhật ký, gửi lại không ghi thêm', async () => {
    expect(
      (await put('CHU', 'g2j', { enabled: false }).expect(200)).body,
    ).toEqual({ code: 'g2j', name: 'G2J', isActive: true, enabled: false });
    await put('CHU', 'g2j', { enabled: false }).expect(200);
    expect(await enabledOf('g2j')).toBe(false);
    expect(await allowedAtDesk('g2j')).toBe(false);
    expect(await enabledOf('g2j', 'CHUB')).toBe(true);
    expect(await allowedAtDesk('g2j', 'CHUB')).toBe(true);
    await put('CHU', 'g2j', { enabled: true }).expect(200);
    expect(await enabledOf('g2j')).toBe(true);
    expect(await audits('hotel.non_refundable_channel_updated')).toEqual([
      {
        actor_id: ids.CHU,
        target_id: hotelA,
        details: { channelCode: 'g2j', enabledFrom: true, enabledTo: false },
      },
      {
        actor_id: ids.CHU,
        target_id: hotelA,
        details: { channelCode: 'g2j', enabledFrom: false, enabledTo: true },
      },
    ]);
  });

  it('người khác 403, chưa đăng nhập 401, kênh lạ 404, sai 400', async () => {
    for (const who of ['QL', 'LT', 'KT']) {
      await http().get(PATH).set(auth(who)).expect(403);
      await put(who, 'g2j', { enabled: false }).expect(403);
    }
    await http().get(PATH).expect(401);
    await http().put(`${PATH}/g2j`).send({ enabled: false }).expect(401);
    await put('CHU', 'khong_co', { enabled: false }).expect(404);
    await put('CHU', 'direct', { enabled: true }).expect(400);
    await put('CHU', 'walk_in', { enabled: true }).expect(400);
    await put('CHU', 'g2j', {}).expect(400);
    await put('CHU', 'g2j', { enabled: false, hotelId: hotelB }).expect(400);
    expect(await enabledOf('g2j')).toBe(true);
  });
});

describe('áp vào đơn', () => {
  it('kênh tắt: 409, không ghi nhật ký; khách sạn khác vẫn đánh dấu được', async () => {
    const id = await booking();
    const other = await booking('g2j', false, hotelB);
    await put('CHU', 'g2j', { enabled: false }).expect(200);
    const before = (await audits('booking.non_refundable_updated')).length;
    for (const who of ['CHU', 'QL', 'LT'])
      await mark(who, id, true).expect(409);
    expect(await flag(id)).toBe(false);
    expect(await audits('booking.non_refundable_updated')).toHaveLength(before);
    await mark('CHUB', other, true).expect(200);
    await put('CHU', 'g2j', { enabled: true }).expect(200);
    await mark('LT', id, true).expect(200);
  });

  it('đơn đã đánh dấu trước khi tắt: giữ cờ, sửa được, bỏ được, không đánh dấu lại', async () => {
    const id = await booking();
    await mark('LT', id, true).expect(200);
    await put('CHU', 'g2j', { enabled: false }).expect(200);
    expect(await flag(id)).toBe(true);
    await mark('LT', id, true).expect(200);
    await pool.query(
      `UPDATE bookings SET status = 'cancelled', non_refundable = non_refundable
       WHERE id = $1`,
      [id],
    );
    expect(await flag(id)).toBe(true);
    await mark('LT', id, false).expect(200);
    await mark('LT', id, true).expect(409);
  });

  it('database chặn cả lúc tạo đơn có cờ', async () => {
    await booking('g2j', true);
    await put('CHU', 'g2j', { enabled: false }).expect(200);
    await expect(booking('g2j', true)).rejects.toMatchObject(REJECTED);
    await expect(booking('direct', true)).rejects.toMatchObject(REJECTED);
    await expect(booking('walk_in', true)).rejects.toMatchObject(REJECTED);
    await booking('g2j', false);
    await expect(
      pool.query(
        `INSERT INTO hotel_non_refundable_channels VALUES ($1, 'direct', true)`,
        [hotelA],
      ),
    ).rejects.toMatchObject({
      constraint: 'hotel_non_refundable_channels_not_system',
    });
  });

  it('đua: đánh dấu chờ lượt tắt đang dở rồi bị từ chối', async () => {
    const id = await booking();
    const tx = await pool.connect();
    try {
      await tx.query('BEGIN');
      await tx.query(
        `SELECT pg_advisory_xact_lock(
           hashtextextended('non_refundable_channel:' || $1 || ':g2j', 0))`,
        [hotelA],
      );
      await tx.query(
        `INSERT INTO hotel_non_refundable_channels VALUES ($1, 'g2j', false)`,
        [hotelA],
      );
      const marking = mark('LT', id, true).then((r) => r.status);
      await waitForAdvisoryWaiter();
      await tx.query('COMMIT');
      expect(await marking).toBe(409);
      expect(await flag(id)).toBe(false);
    } finally {
      await tx.query('ROLLBACK');
      tx.release();
    }
  });

  it('đua: tắt kênh chờ lượt đánh dấu đang dở, đơn đó giữ cờ', async () => {
    const id = await booking();
    const tx = await pool.connect();
    try {
      await tx.query('BEGIN');
      await tx.query(
        'UPDATE bookings SET non_refundable = true WHERE id = $1',
        [id],
      );
      const disabling = put('CHU', 'g2j', { enabled: false }).then(
        (r) => r.status,
      );
      await waitForAdvisoryWaiter();
      await tx.query('COMMIT');
      expect(await disabling).toBe(200);
      expect(await flag(id)).toBe(true);
    } finally {
      await tx.query('ROLLBACK');
      tx.release();
    }
  });
});
