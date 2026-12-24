import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import type { OutboxEvent } from '../src/outbox/outbox.worker.js';
import {
  PUSH_SENDER,
  type PushMessage,
  type PushResult,
  type PushSender,
} from '../src/push/fcm.client.js';
import { PushNotifier } from '../src/push/push.notifier.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const NICKNAME = 'Gau Truc';
const token = (name: string) => `fcm-${name}-`.padEnd(64, 'x');

/** Ghi lại mọi tin, trả kết quả theo token. */
class FakeSender implements PushSender {
  readonly sent: PushMessage[] = [];
  readonly results = new Map<string, PushResult>();
  send(message: PushMessage): Promise<PushResult> {
    this.sent.push(message);
    return Promise.resolve(
      this.results.get(message.token) ?? { outcome: 'sent' },
    );
  }
}

interface Hotel {
  id: string;
  tokens: Record<string, string>;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let notifier: PushNotifier;
let passwordHash: string;
const sender = new FakeSender();
let a: Hotel;
let b: Hotel;

const call = (sessionToken: string, method: 'put' | 'delete', body?: object) =>
  request(app.getHttpServer())
    [method]('/device-tokens/current')
    .set('Authorization', `Bearer ${sessionToken}`)
    .send(body);

const register = (sessionToken: string, device: string, platform = 'android') =>
  call(sessionToken, 'put', { token: token(device), platform });

async function login(hotelCode: string, staffCode: string): Promise<string> {
  const response = await request(app.getHttpServer())
    .post('/auth/login')
    .send({ hotelCode, staffCode, password: PASSWORD })
    .expect(200);
  return (response.body as { token: string }).token;
}

async function addHotel(code: string): Promise<Hotel> {
  const { rows } = await pool.query<{ id: string }>(
    'INSERT INTO hotels (name, code) VALUES ($1, $1) RETURNING id',
    [code],
  );
  const { id } = rows[0];
  await pool.query(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     SELECT $1, c, c, r, $2, m FROM (VALUES
       ('LT', 'receptionist', false), ('LT2', 'receptionist', false),
       ('CHU', 'owner', false), ('KT', 'accountant', false), ('MOI', 'receptionist', true)
     ) AS t (c, r, m)`,
    [id, passwordHash],
  );
  const tokens: Record<string, string> = {};
  for (const staffCode of ['LT', 'LT2', 'CHU', 'KT', 'MOI']) {
    tokens[staffCode] = await login(code, staffCode);
  }
  return { id, tokens };
}

/** Đơn khách đặt (cần nhận) hoặc đơn quầy tự nhập, đã xác nhận. */
async function order(hotel: Hotel, needsAck = true): Promise<OutboxEvent> {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, guest_nickname, status, needs_ack)
     VALUES ($1, 'direct', $2, 'confirmed', $3) RETURNING id`,
    [hotel.id, NICKNAME, needsAck],
  );
  return event(hotel, rows[0].id);
}

const event = (
  hotel: Hotel,
  bookingId: string,
  type: OutboxEvent['type'] = 'booking.confirmed',
  createdAt = new Date(),
): OutboxEvent => ({ id: '1', type, hotelId: hotel.id, bookingId, createdAt });

const devices = async () =>
  (
    await pool.query<{ token: string }>(
      'SELECT token FROM device_tokens ORDER BY token',
    )
  ).rows.map((row) => row.token);

const sentTo = () => sender.sent.map((m) => m.token).sort();

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const { AppModule } = await import('../src/app.module.js');
  const { PushModule } = await import('../src/push/push.module.js');
  const hasher = new PasswordHasher({ logN: 10 });
  passwordHash = await hasher.hash(PASSWORD);
  app = (
    await Test.createTestingModule({ imports: [AppModule, PushModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      .overrideProvider(PUSH_SENDER)
      .useValue(sender)
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();
  notifier = app.get(PushNotifier);
  notifier.retryDelaysMs = [0, 0];
  a = await addHotel('KSA');
  b = await addHotel('KSB');
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  sender.sent.length = 0;
  sender.results.clear();
  await pool.query('DELETE FROM device_tokens');
});

describe('đăng ký máy', () => {
  it('chưa đăng nhập 401, kế toán 403, chưa đổi mật khẩu tạm 403', async () => {
    await request(app.getHttpServer())
      .put('/device-tokens/current')
      .send({ token: token('x'), platform: 'android' })
      .expect(401);
    await register(a.tokens.KT, 'kt').expect(403);
    await call(a.tokens.KT, 'delete').expect(403);
    await register(a.tokens.MOI, 'moi').expect(403);
    expect(await devices()).toEqual([]);
  });

  it('token sai dạng hoặc thừa trường thì 400', async () => {
    await call(a.tokens.LT, 'put', {
      token: 'ngan',
      platform: 'android',
    }).expect(400);
    await call(a.tokens.LT, 'put', {
      token: `${token('a')} <script>`,
      platform: 'android',
    }).expect(400);
    await call(a.tokens.LT, 'put', {
      token: token('a'),
      platform: 'symbian',
    }).expect(400);
    await call(a.tokens.LT, 'put', {
      token: token('a'),
      platform: 'android',
      hotelId: b.id,
    }).expect(400);
  });

  it('đăng ký lại nhiều lần vẫn một dòng; FCM đổi token thì bỏ token cũ', async () => {
    await register(a.tokens.LT, 'cu').expect(204);
    await register(a.tokens.LT, 'cu').expect(204);
    expect(await devices()).toEqual([token('cu')]);
    await register(a.tokens.LT, 'moi').expect(204);
    expect(await devices()).toEqual([token('moi')]);
  });

  it('máy đổi người đăng nhập thì chuyển sang người mới, khách sạn mới', async () => {
    await register(a.tokens.LT, 'chung').expect(204);
    await register(b.tokens.LT, 'chung').expect(204);
    const { rows } = await pool.query<{ hotel_id: string }>(
      'SELECT hotel_id FROM device_tokens',
    );
    expect(rows).toEqual([{ hotel_id: b.id }]);
  });

  it('xoá chỉ xoá máy của phiên mình, xoá lại vẫn 204', async () => {
    await register(a.tokens.LT, 'lt').expect(204);
    await register(a.tokens.CHU, 'chu').expect(204);
    await call(a.tokens.LT, 'delete').expect(204);
    await call(a.tokens.LT, 'delete').expect(204);
    expect(await devices()).toEqual([token('chu')]);
  });
});

describe('báo đơn mới', () => {
  it('chỉ máy nhận đơn của đúng khách sạn, tin không có thông tin khách', async () => {
    await register(a.tokens.LT, 'a-lt').expect(204);
    await register(a.tokens.CHU, 'a-chu', 'ios').expect(204);
    await register(b.tokens.LT, 'b-lt').expect(204);
    const created = await order(a);
    expect(await notifier.notify(created)).toBe(2);
    expect(sentTo()).toEqual([token('a-chu'), token('a-lt')]);
    for (const message of sender.sent) {
      expect(message).toEqual({
        token: message.token,
        bookingId: created.bookingId,
      });
    }
    expect(JSON.stringify(sender.sent)).not.toContain(NICKNAME);
  });

  it('kế toán đã có token (đổi vai trò) cũng không nhận', async () => {
    const { rows } = await pool.query<{ staffId: string; sessionId: string }>(
      `SELECT s.id AS "staffId", ss.id AS "sessionId" FROM staff s
       JOIN staff_sessions ss ON ss.staff_id = s.id
       WHERE s.hotel_id = $1 AND s.code = 'KT' AND ss.revoked_at IS NULL LIMIT 1`,
      [a.id],
    );
    await pool.query(
      `INSERT INTO device_tokens (token, hotel_id, staff_id, session_id, platform)
       VALUES ($1, $2, $3, $4, 'android')`,
      [token('kt'), a.id, rows[0].staffId, rows[0].sessionId],
    );
    expect(await notifier.notify(await order(a))).toBe(0);
  });

  it('đơn quầy tự nhập, đơn đã nhận, sự kiện khác, sự kiện quá cũ: không báo', async () => {
    await register(a.tokens.LT, 'a-lt').expect(204);
    expect(await notifier.notify(await order(a, false))).toBe(0);
    const acked = await order(a);
    await pool.query(
      `UPDATE booking_acks SET status = 'acknowledged', acknowledged_at = now(),
         acknowledged_by = (SELECT id FROM staff WHERE hotel_id = $2 AND code = 'LT')
       WHERE booking_id = $1`,
      [acked.bookingId, a.id],
    );
    expect(await notifier.notify(acked)).toBe(0);
    const fresh = await order(a);
    expect(
      await notifier.notify(event(a, fresh.bookingId, 'booking.held')),
    ).toBe(0);
    expect(
      await notifier.notify(
        event(
          a,
          fresh.bookingId,
          'booking.confirmed',
          new Date(Date.now() - 11 * 60_000),
        ),
      ),
    ).toBe(0);
    expect(sender.sent).toEqual([]);
  });

  it('token hỏng thì xoá, lỗi tạm thời thì giữ', async () => {
    await register(a.tokens.LT, 'hong').expect(204);
    await register(a.tokens.LT2, 'tam').expect(204);
    await register(a.tokens.CHU, 'tot').expect(204);
    sender.results.set(token('hong'), {
      outcome: 'invalid_token',
      code: 'UNREGISTERED',
    });
    sender.results.set(token('tam'), {
      outcome: 'failed',
      code: '503_UNAVAILABLE',
    });
    expect(await notifier.notify(await order(a))).toBe(1);
    expect(await devices()).toEqual([token('tam'), token('tot')]);
    // Máy chủ đặt nhầm khoá của dự án Firebase khác: không được xoá sạch máy quầy.
    for (const name of ['tam', 'tot']) {
      sender.results.set(token(name), {
        outcome: 'failed',
        code: '403_SENDER_ID_MISMATCH',
      });
    }
    expect(await notifier.notify(await order(a))).toBe(0);
    expect(await devices()).toEqual([token('tam'), token('tot')]);
  });

  it('đăng xuất thì máy thôi nhận và token bị dọn', async () => {
    const session = await login('KSA', 'LT2');
    await register(session, 'ra-ve').expect(204);
    await request(app.getHttpServer())
      .post('/auth/logout')
      .set('Authorization', `Bearer ${session}`)
      .expect(204);
    expect(await notifier.notify(await order(a))).toBe(0);
    expect(await devices()).toEqual([]);
  });
});
