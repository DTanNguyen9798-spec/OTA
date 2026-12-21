import { EventEmitter } from 'node:events';
import { Logger } from '@nestjs/common';
import type { AuthorizationService } from '@nestjs/authorization';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { WebSocket } from 'ws';
import type { OutboxEvent } from '../outbox/outbox.worker.js';
import type { SessionService } from '../staff/session.service.js';
import {
  CLOSE_FORBIDDEN,
  CLOSE_UNAUTHENTICATED,
  FrontDeskGateway,
  HEARTBEAT_MS,
} from './front-desk.gateway.js';

const HOTEL_A = '00000000-0000-4000-8000-0000000000a1';
const HOTEL_B = '00000000-0000-4000-8000-0000000000a2';
const BOOKING = '00000000-0000-4000-8000-0000000000b1';
// Dữ liệu riêng tư: không được lọt vào tin gửi quầy hay log.
const FULL_NAME = 'Nguyen Van A';
const PHONE = '0900000000';

class FakeSocket extends EventEmitter {
  readyState: number = WebSocket.OPEN;
  sent: { event: string; data: Record<string, unknown> }[] = [];
  raw: string[] = [];
  send = vi.fn((text: string) => {
    this.raw.push(text);
    this.sent.push(JSON.parse(text) as FakeSocket['sent'][number]);
  });
  close = vi.fn(() => {
    if (this.readyState === WebSocket.CLOSED) return;
    this.readyState = WebSocket.CLOSED;
    this.emit('close');
  });
  ping = vi.fn();
  terminate = vi.fn(() => this.close());
  events = () => this.sent.map((m) => m.event);
}

interface User {
  hotelId: string;
  sessionId: string;
  mustChangePassword: boolean;
}

function setup() {
  const users = new Map<string, User>();
  const active = new Set<string>();
  const sessions = {
    findUser: vi.fn((token: string) => Promise.resolve(users.get(token) ?? null)),
    findActiveIds: vi.fn((ids: string[]) =>
      Promise.resolve(new Set(ids.filter((id) => active.has(id)))),
    ),
  };
  const can = vi.fn().mockResolvedValue(true);
  const gateway = new FrontDeskGateway(
    sessions as unknown as SessionService,
    { can } as unknown as AuthorizationService,
  );

  const flush = () => new Promise((resolve) => setImmediate(resolve));
  async function connect(
    token: string,
    user?: Partial<User>,
  ): Promise<FakeSocket> {
    if (user) {
      const full: User = {
        hotelId: HOTEL_A,
        sessionId: `s-${token}`,
        mustChangePassword: false,
        ...user,
      };
      users.set(token, full);
      active.add(full.sessionId);
    }
    const socket = new FakeSocket();
    gateway.handleConnection(socket as unknown as WebSocket);
    socket.emit(
      'message',
      Buffer.from(JSON.stringify({ event: 'auth', data: { token } })),
    );
    await flush();
    return socket;
  }
  return { gateway, sessions, can, active, connect, flush };
}

function event(over: Partial<OutboxEvent> = {}): OutboxEvent {
  return {
    id: '501',
    type: 'booking.confirmed',
    hotelId: HOTEL_A,
    bookingId: BOOKING,
    createdAt: new Date(Date.now() - 30_000),
    ...over,
  };
}

afterEach(() => {
  vi.restoreAllMocks();
  vi.useRealTimers();
});

describe('FrontDeskGateway: dang nhap kenh', () => {
  it('token dung thi nhan ready kem nhip heartbeat', async () => {
    const { connect } = setup();
    const socket = await connect('t1', {});
    expect(socket.sent).toEqual([
      { event: 'ready', data: { heartbeatSeconds: HEARTBEAT_MS / 1000 } },
    ]);
    expect(socket.close).not.toHaveBeenCalled();
  });

  it('token sai thi dong 4401', async () => {
    const { connect } = setup();
    const socket = await connect('khong-co');
    expect(socket.close).toHaveBeenCalledWith(
      CLOSE_UNAUTHENTICATED,
      'unauthenticated',
    );
    expect(socket.sent).toEqual([]);
  });

  it('tin khong phai auth thi dong 4401, khong tra cuu phien', async () => {
    const { gateway, sessions, flush } = setup();
    const socket = new FakeSocket();
    gateway.handleConnection(socket as unknown as WebSocket);
    socket.emit('message', Buffer.from('khong phai json'));
    await flush();
    expect(sessions.findUser).not.toHaveBeenCalled();
    expect(socket.close).toHaveBeenCalledWith(
      CLOSE_UNAUTHENTICATED,
      'unauthenticated',
    );
  });

  it('chua doi mat khau tam hoac khong co quyen thi dong 4403', async () => {
    const { connect, can } = setup();
    const temp = await connect('t1', { mustChangePassword: true });
    expect(temp.close).toHaveBeenCalledWith(
      CLOSE_FORBIDDEN,
      'password_change_required',
    );
    can.mockResolvedValueOnce(false);
    const noRole = await connect('t2', {});
    expect(noRole.close).toHaveBeenCalledWith(CLOSE_FORBIDDEN, 'forbidden');
  });

  it('khong dang nhap trong 5 giay thi dong', () => {
    vi.useFakeTimers();
    const { gateway } = setup();
    const socket = new FakeSocket();
    gateway.handleConnection(socket as unknown as WebSocket);
    vi.advanceTimersByTime(5_000);
    expect(socket.close).toHaveBeenCalledWith(
      CLOSE_UNAUTHENTICATED,
      'auth_timeout',
    );
  });
});

describe('FrontDeskGateway.push: phat dung khach san', () => {
  it('chi quay cua khach san trong su kien nhan tin', async () => {
    const { gateway, connect } = setup();
    const a1 = await connect('a1', { hotelId: HOTEL_A });
    const a2 = await connect('a2', { hotelId: HOTEL_A });
    const b1 = await connect('b1', { hotelId: HOTEL_B });

    await gateway.push(event(), new AbortController().signal);

    for (const socket of [a1, a2]) {
      expect(socket.events()).toEqual(['ready', 'booking.confirmed']);
    }
    expect(b1.events()).toEqual(['ready']);
  });

  it('payload chi co ma su kien, ma don, gio tao va tuoi tinh o may chu', async () => {
    const { gateway, connect } = setup();
    const socket = await connect('a1', {});
    const createdAt = new Date(Date.now() - 30_000);
    // Cột thừa giả lập: gateway không được đưa vào tin.
    const leaky = {
      ...event({ createdAt }),
      guestFullName: FULL_NAME,
      guestPhone: PHONE,
    } as OutboxEvent;
    await gateway.push(leaky, new AbortController().signal);

    const message = socket.sent[1];
    expect(Object.keys(message.data).sort()).toEqual(
      ['ageSeconds', 'bookingId', 'createdAt', 'eventId'].sort(),
    );
    expect(message.data).toMatchObject({
      eventId: '501',
      bookingId: BOOKING,
      createdAt: createdAt.toISOString(),
    });
    expect(message.data.ageSeconds).toBeGreaterThanOrEqual(29);
    expect(message.data.ageSeconds).toBeLessThanOrEqual(31);
    const raw = socket.raw.join('\n');
    expect(raw).not.toContain(FULL_NAME);
    expect(raw).not.toContain(PHONE);
  });

  it('gio tao o tuong lai (lech dong ho) thi tuoi la 0', async () => {
    const { gateway, connect } = setup();
    const socket = await connect('a1', {});
    await gateway.push(
      event({ createdAt: new Date(Date.now() + 60_000) }),
      new AbortController().signal,
    );
    expect(socket.sent[1].data.ageSeconds).toBe(0);
  });

  it('phien da thu hoi thi ngat kenh 4401, khong gui', async () => {
    const { gateway, connect, active } = setup();
    const socket = await connect('a1', { sessionId: 'sess-1' });
    active.delete('sess-1');
    await gateway.push(event(), new AbortController().signal);
    expect(socket.close).toHaveBeenCalledWith(
      CLOSE_UNAUTHENTICATED,
      'session_ended',
    );
    expect(socket.events()).toEqual(['ready']);
  });

  it('kenh da ngat thi khong con nhan tin', async () => {
    const { gateway, connect, sessions } = setup();
    const socket = await connect('a1', {});
    socket.close();
    await gateway.push(event(), new AbortController().signal);
    expect(socket.send).toHaveBeenCalledTimes(1); // chỉ 'ready'
    expect(sessions.findActiveIds).not.toHaveBeenCalled();
  });

  it('bi huy (abort) thi bao loi de outbox gui lai, khong gui nua', async () => {
    const { gateway, connect } = setup();
    const socket = await connect('a1', {});
    const controller = new AbortController();
    controller.abort();
    await expect(gateway.push(event(), controller.signal)).rejects.toThrow();
    expect(socket.events()).toEqual(['ready']);
  });

  it('loi tra cuu phien thi nem ra de outbox gui lai', async () => {
    const { gateway, connect, sessions } = setup();
    await connect('a1', {});
    sessions.findActiveIds.mockRejectedValueOnce(new Error('db'));
    await expect(
      gateway.push(event(), new AbortController().signal),
    ).rejects.toThrow('db');
  });
});

describe('FrontDeskGateway.notifyHotel', () => {
  it('chi gui cho khach san duoc chi dinh', async () => {
    const { gateway, connect } = setup();
    const a = await connect('a1', { hotelId: HOTEL_A });
    const b = await connect('b1', { hotelId: HOTEL_B });
    await gateway.notifyHotel(HOTEL_B, 'rooms.changed', { n: 1 });
    expect(a.events()).toEqual(['ready']);
    expect(b.sent[1]).toEqual({ event: 'rooms.changed', data: { n: 1 } });
  });
});

describe('FrontDeskGateway: log khong lo thong tin khach', () => {
  it('loi khi mo kenh chi ghi ten loi, khong ghi noi dung', async () => {
    const error = vi.spyOn(Logger.prototype, 'error').mockImplementation(() => {});
    const { connect, sessions } = setup();
    sessions.findUser.mockRejectedValueOnce(
      new Error(`khach ${FULL_NAME} ${PHONE}`),
    );
    // Token dài, dễ nhận ra: không trùng ngẫu nhiên với chuỗi khác trong log.
    const TOKEN = 'token-gia-de-nhan-ra-ZQXJ7W4K9P';
    const socket = await connect(TOKEN);
    expect(socket.close).toHaveBeenCalledWith(1011);
    expect(error).toHaveBeenCalledTimes(1);
    const logged = JSON.stringify(error.mock.calls);
    expect(logged).not.toContain(FULL_NAME);
    expect(logged).not.toContain(PHONE);
    expect(logged).not.toContain(TOKEN);
  });

  it('heartbeat loi tra cuu phien chi ghi ten loi', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    const warn = vi.spyOn(Logger.prototype, 'warn').mockImplementation(() => {});
    const { gateway, connect, sessions } = setup();
    const socket = await connect('a1', {});
    gateway.afterInit();
    try {
      sessions.findActiveIds.mockRejectedValueOnce(
        new Error(`khach ${FULL_NAME} ${PHONE}`),
      );
      await vi.advanceTimersByTimeAsync(HEARTBEAT_MS);

      expect(socket.ping).toHaveBeenCalledTimes(1);
      expect(socket.events()).toEqual(['ready', 'heartbeat']);
      expect(warn).toHaveBeenCalledTimes(1);
      const logged = JSON.stringify(warn.mock.calls);
      expect(logged).not.toContain(FULL_NAME);
      expect(logged).not.toContain(PHONE);
    } finally {
      gateway.onModuleDestroy();
    }
  });

  it('khong tra loi ping lan truoc thi ngat han', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    const { gateway, connect } = setup();
    const socket = await connect('a1', {});
    gateway.afterInit();
    try {
      await vi.advanceTimersByTimeAsync(HEARTBEAT_MS);
      await vi.advanceTimersByTimeAsync(HEARTBEAT_MS);
      expect(socket.terminate).toHaveBeenCalledTimes(1);
    } finally {
      gateway.onModuleDestroy();
    }
  });
});
