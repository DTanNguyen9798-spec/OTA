import type { AddressInfo, Server, Socket } from 'node:net';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { WsAdapter } from '@nestjs/platform-ws';
import { Test } from '@nestjs/testing';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { type ClientOptions, WebSocket } from 'ws';
import { FrontDeskGateway } from '../src/notification/front-desk.gateway.js';
import { SessionService } from '../src/staff/session.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';
import { futureDate } from './support/future-date.js';

const DATE = futureDate();

const PASSWORD = 'mat-khau-dung-1';
const NICKNAME = 'Gau Truc';

interface Message {
  event: string;
  data: Record<string, unknown>;
}
interface Hotel {
  tokens: Record<string, string>;
  standard: string;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let passwordHash: string;
let a: Hotel;
let b: Hotel;
const desks: Desk[] = [];

/** Một máy ở quầy. */
class Desk {
  readonly messages: Message[] = [];
  readonly closed: Promise<{ code: number; reason: string }>;
  readonly socket: WebSocket;

  constructor(options: ClientOptions = {}) {
    const { port } = (app.getHttpServer() as Server).address() as AddressInfo;
    this.socket = new WebSocket(`ws://127.0.0.1:${port}/front-desk`, options);
    this.socket.on('message', (data: Buffer) => {
      this.messages.push(JSON.parse(data.toString()) as Message);
    });
    this.closed = new Promise((resolve) => {
      this.socket.on('close', (code, reason) =>
        resolve({ code, reason: reason.toString() }),
      );
    });
    desks.push(this);
  }

  async send(text: string): Promise<this> {
    await new Promise((resolve) => this.socket.once('open', resolve));
    this.socket.send(text);
    return this;
  }

  auth(token: string) {
    return this.send(JSON.stringify({ event: 'auth', data: { token } }));
  }

  orders() {
    return this.messages.filter((m) => m.event.startsWith('booking.'));
  }
}

async function openDesk(token: string): Promise<Desk> {
  const desk = await new Desk().auth(token);
  await vi.waitFor(() => expect(desk.messages[0]?.event).toBe('ready'));
  return desk;
}

const post = (token: string, path: string, body: object = {}) =>
  request(app.getHttpServer())
    .post(path)
    .set('Authorization', `Bearer ${token}`)
    .send(body);

async function hold(hotel: Hotel): Promise<string> {
  const response = await post(hotel.tokens.LT, '/bookings', {
    channelCode: 'zalo',
    guestNickname: NICKNAME,
    rooms: [
      {
        roomTypeId: hotel.standard,
        stayType: 'hour',
        startsAt: `${DATE}T14:00:00+07:00`,
        endsAt: `${DATE}T16:00:00+07:00`,
      },
    ],
  }).expect(201);
  return (response.body as { bookingId: string }).bookingId;
}

const outboxEmpty = () =>
  vi.waitFor(
    async () =>
      expect((await pool.query('SELECT 1 FROM outbox_events')).rowCount).toBe(
        0,
      ),
    { timeout: 5_000 },
  );

async function login(hotelCode: string, staffCode: string): Promise<string> {
  const response = await request(app.getHttpServer())
    .post('/auth/login')
    .send({ hotelCode, staffCode, password: PASSWORD })
    .expect(200);
  return (response.body as { token: string }).token;
}

async function addHotel(code: string): Promise<Hotel> {
  const hotel = await pool.query<{ id: string }>(
    'INSERT INTO hotels (name, code) VALUES ($1, $1) RETURNING id',
    [code],
  );
  const { id } = hotel.rows[0];
  await pool.query(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     SELECT $1, c, c, r, $2, m FROM (VALUES
       ('LT', 'receptionist', false), ('KT', 'accountant', false), ('MOI', 'receptionist', true)
     ) AS t (c, r, m)`,
    [id, passwordHash],
  );
  const types = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard') RETURNING id`,
    [id],
  );
  await pool.query(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     SELECT $1, $2, 'P' || n FROM generate_series(1, 20) n`,
    [id, types.rows[0].id],
  );
  const tokens: Record<string, string> = {};
  for (const staffCode of ['LT', 'KT', 'MOI']) {
    tokens[staffCode] = await login(code, staffCode);
  }
  return { tokens, standard: types.rows[0].id };
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const { ServerModule } = await import('../src/server.module.js');
  const hasher = new PasswordHasher({ logN: 10 });
  passwordHash = await hasher.hash(PASSWORD);
  app = (
    await Test.createTestingModule({ imports: [ServerModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      .compile()
  ).createNestApplication<INestApplication<App>>();
  app.useWebSocketAdapter(new WsAdapter(app));
  await app.listen(0, '127.0.0.1');
  a = await addHotel('KSA');
  b = await addHotel('KSB');
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

afterEach(async () => {
  vi.restoreAllMocks();
  for (const desk of desks.splice(0)) desk.socket.terminate();
  await outboxEmpty();
});

describe('mở kênh', () => {
  it.each([
    ['token sai', JSON.stringify({ event: 'auth', data: { token: 'sai' } })],
    ['không phải JSON', 'xin chao'],
    ['tin khác tin đăng nhập', JSON.stringify({ event: 'ping', data: {} })],
  ])('%s thì bị ngắt với 4401', async (_, text) => {
    const desk = await new Desk().send(text);
    expect((await desk.closed).code).toBe(4401);
    expect(desk.messages).toEqual([]);
  });

  it('kế toán và người chưa đổi mật khẩu tạm bị ngắt với 4403', async () => {
    const accountant = await new Desk().auth(a.tokens.KT);
    expect(await accountant.closed).toEqual({
      code: 4403,
      reason: 'forbidden',
    });
    const newcomer = await new Desk().auth(a.tokens.MOI);
    expect(await newcomer.closed).toEqual({
      code: 4403,
      reason: 'password_change_required',
    });
  });

  it.each([
    [
      'tin 2 KB trước khi đăng nhập (quá maxPayload)',
      1009,
      (socket: WebSocket) => socket.send('x'.repeat(2_000)),
    ],
    [
      // Khung từ client bắt buộc có mặt nạ, ghi thẳng vào TCP để gửi khung sai.
      'khung hỏng (không có mặt nạ)',
      1002,
      (socket: WebSocket) =>
        (socket as unknown as { _socket: Socket })._socket.write(
          Buffer.from([0x81, 0x02, 0x68, 0x69]),
        ),
    ],
  ])(
    '%s: chỉ đóng kết nối đó, tiến trình không sập',
    async (_, code, attack) => {
      const uncaught = vi.fn();
      process.on('uncaughtExceptionMonitor', uncaught);
      try {
        const desk = await openDesk(a.tokens.LT);
        const bad = new Desk();
        await new Promise((resolve) => bad.socket.once('open', resolve));
        attack(bad.socket);
        expect((await bad.closed).code).toBe(code);
        await hold(a);
        await vi.waitFor(() => expect(desk.orders()).toHaveLength(1), 5_000);
        expect(uncaught).not.toHaveBeenCalled();
      } finally {
        process.off('uncaughtExceptionMonitor', uncaught);
      }
    },
  );

  it('nối mà không đăng nhập thì bị ngắt sau 5 giây', async () => {
    const desk = new Desk();
    expect(await desk.closed).toEqual({ code: 4401, reason: 'auth_timeout' });
  });
});

describe('kiểm tra định kỳ', () => {
  const beat = () =>
    app.get(FrontDeskGateway, { strict: false })['checkDesks']();

  it('ngắt máy không còn trả lời, giữ máy còn sống', async () => {
    const alive = await openDesk(a.tokens.LT);
    const pinged = new Promise((resolve) => alive.socket.once('ping', resolve));
    const dead = await new Desk({ autoPong: false }).auth(a.tokens.LT);
    await vi.waitFor(() => expect(dead.messages[0]?.event).toBe('ready'));

    await beat();
    await pinged;
    expect(alive.messages.at(-1)?.event).toBe('heartbeat');
    // Một vòng đi về nữa, để chắc chắn máy chủ đã nhận pong ở trên.
    const pong = new Promise((resolve) => alive.socket.once('pong', resolve));
    alive.socket.ping();
    await pong;

    await beat();
    expect((await dead.closed).code).toBe(1006);
    expect(alive.socket.readyState).toBe(WebSocket.OPEN);
  });

  it('ngắt máy có phiên đã hết hạn dù không có đơn nào', async () => {
    const token = await login('KSA', 'LT');
    const desk = await openDesk(token);
    await pool.query(
      `UPDATE staff_sessions SET expires_at = now()
       WHERE id = (SELECT id FROM staff_sessions ORDER BY created_at DESC LIMIT 1)`,
    );
    await beat();
    expect((await desk.closed).reason).toBe('session_ended');
  });
});

describe('báo đơn', () => {
  it('mọi máy của khách sạn nhận đúng thứ tự, khách sạn khác không thấy', async () => {
    const first = await openDesk(a.tokens.LT);
    const second = await openDesk(a.tokens.LT);
    const other = await openDesk(b.tokens.LT);

    const bookingId = await hold(a);
    await post(a.tokens.LT, `/bookings/${bookingId}/confirm`).expect(200);
    await post(a.tokens.LT, `/bookings/${bookingId}/cancel`).expect(200);
    await vi.waitFor(() => {
      for (const desk of [first, second]) {
        expect(desk.orders().map((m) => m.event)).toEqual([
          'booking.held',
          'booking.confirmed',
          'booking.cancelled',
        ]);
      }
    }, 10_000);
    // Đơn của B tới nơi nghĩa là kênh B vẫn chạy, và chỉ có đúng đơn của B.
    const otherBooking = await hold(b);
    await vi.waitFor(() => expect(other.orders()).toHaveLength(1), 5_000);
    expect(other.orders()[0].data.bookingId).toBe(otherBooking);
    expect(first.orders()).toHaveLength(3);
  });

  it('tin chỉ có mã và thời gian, không có biệt danh', async () => {
    const desk = await openDesk(a.tokens.LT);
    const bookingId = await hold(a);
    await vi.waitFor(() => expect(desk.orders()).toHaveLength(1), 5_000);
    const { data } = desk.orders()[0];
    expect(Object.keys(data).sort()).toEqual([
      'ageSeconds',
      'bookingId',
      'createdAt',
      'eventId',
    ]);
    expect(data.bookingId).toBe(bookingId);
    expect(data.ageSeconds).toBeLessThan(10);
    expect(JSON.stringify(desk.messages)).not.toContain(NICKNAME);
  });

  it('sự kiện tồn lâu vẫn tới, kèm tuổi để app khỏi reo', async () => {
    const desk = await openDesk(a.tokens.LT);
    const bookingId = await hold(a);
    await outboxEmpty();
    await pool.query(
      `INSERT INTO outbox_events (hotel_id, booking_id, type, created_at)
       SELECT hotel_id, id, 'booking.expired', now() - interval '1 hour'
       FROM bookings WHERE id = $1`,
      [bookingId],
    );
    await vi.waitFor(() => expect(desk.orders()).toHaveLength(2), 5_000);
    expect(desk.orders()[1].data.ageSeconds).toBeGreaterThanOrEqual(3_600);
  });

  it('database lỗi lúc kiểm tra phiên thì gửi lại, không mất đơn', async () => {
    const desk = await openDesk(a.tokens.LT);
    const check = vi
      .spyOn(app.get(SessionService, { strict: false }), 'findActiveIds')
      .mockRejectedValueOnce(new Error('mat ket noi'));
    await hold(a);
    await vi.waitFor(() => expect(desk.orders()).toHaveLength(1), 10_000);
    expect(check).toHaveBeenCalledTimes(2);
  });

  it('đăng xuất thì kênh đang mở bị ngắt và không nhận đơn mới', async () => {
    const token = await login('KSA', 'LT');
    const leaving = await openDesk(token);
    const staying = await openDesk(a.tokens.LT);
    await post(token, '/auth/logout').expect(204);
    await hold(a);
    await vi.waitFor(() => expect(staying.orders()).toHaveLength(1), 5_000);
    expect(await leaving.closed).toEqual({
      code: 4401,
      reason: 'session_ended',
    });
    expect(leaving.orders()).toEqual([]);
  });
});
