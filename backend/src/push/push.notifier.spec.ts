import { Logger } from '@nestjs/common';
import type { AuthorizationService } from '@nestjs/authorization';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { DatabaseService } from '../database/database.service.js';
import type { OutboxEvent } from '../outbox/outbox.worker.js';
import type { PushResult, PushSender } from './fcm.client.js';
import { PUSH_MAX_AGE_MS, PushNotifier } from './push.notifier.js';

const HOTEL = '00000000-0000-4000-8000-0000000000a1';
const BOOKING = '00000000-0000-4000-8000-0000000000b1';
const TOKEN_OK = 'fcm-token-ok-SECRET-1';
const TOKEN_DEAD = 'fcm-token-dead-SECRET-2';
// Dữ liệu riêng tư: notifier không nhận chúng, nhưng kiểm để chắc không lọt ra ngoài.
const PHONE = '0900000000';
const GUEST_NAME = 'Nguyen Van A';

interface Call {
  sql: string;
  params: unknown[];
}

function device(token: string, role = 'receptionist') {
  return {
    token,
    staffId: `staff-${token}`,
    hotelId: HOTEL,
    role,
    sessionId: `session-${token}`,
  };
}

function event(over: Partial<OutboxEvent> = {}): OutboxEvent {
  return {
    id: '501',
    type: 'booking.confirmed',
    hotelId: HOTEL,
    bookingId: BOOKING,
    createdAt: new Date(),
    ...over,
  };
}

let calls: Call[];
let logs: string[];
let devices: ReturnType<typeof device>[];
let results: Map<string, PushResult | Error>;
let send: ReturnType<typeof vi.fn>;
let can: ReturnType<typeof vi.fn>;
let cleanupFails: boolean;
let selectFailures: number;

function build(withSender = true) {
  const db = {
    query: vi.fn(async (sql: string, params: unknown[] = []) => {
      calls.push({ sql, params });
      if (cleanupFails && sql.includes('USING staff_sessions'))
        throw new Error('canceling statement due to lock timeout');
      if (sql.includes('SELECT d.token')) {
        if (selectFailures-- > 0) throw new Error(`mat ket noi ${TOKEN_OK}`);
        return devices;
      }
      return [];
    }),
  } as unknown as DatabaseService;
  const authorization = { can } as unknown as AuthorizationService;
  const sender: PushSender = { send } as unknown as PushSender;
  const notifier = new PushNotifier(
    db,
    authorization,
    withSender ? sender : null,
  );
  notifier.retryDelaysMs = [0, 0];
  return notifier;
}

const deletesByToken = () =>
  calls.filter((c) => c.sql.includes('DELETE FROM device_tokens WHERE token'));

beforeEach(() => {
  calls = [];
  logs = [];
  cleanupFails = false;
  selectFailures = 0;
  devices = [device(TOKEN_OK), device(TOKEN_DEAD)];
  results = new Map<string, PushResult | Error>([
    [TOKEN_OK, { outcome: 'sent' }],
    [TOKEN_DEAD, { outcome: 'invalid_token', code: 'UNREGISTERED' }],
  ]);
  send = vi.fn(async ({ token }: { token: string }) => {
    const r = results.get(token) ?? { outcome: 'sent' as const };
    if (r instanceof Error) throw r;
    return r;
  });
  can = vi.fn(async () => true);
  for (const level of ['log', 'warn', 'error'] as const) {
    vi.spyOn(Logger.prototype, level).mockImplementation((message: unknown) => {
      logs.push(String(message));
    });
  }
});

afterEach(() => {
  vi.restoreAllMocks();
  vi.useRealTimers();
});

describe('PushNotifier.notify', () => {
  it('bỏ qua sự kiện cũ hơn PUSH_MAX_AGE_MS: không đọc DB, không gửi', async () => {
    const notifier = build();
    const old = new Date(Date.now() - PUSH_MAX_AGE_MS - 1_000);
    expect(await notifier.notify(event({ createdAt: old }))).toBe(0);
    expect(send).not.toHaveBeenCalled();
    expect(calls).toHaveLength(0);
  });

  it('vẫn gửi khi sự kiện vừa đúng ngưỡng PUSH_MAX_AGE_MS', async () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-12-21T10:00:00Z'));
    const notifier = build();
    const edge = new Date(Date.now() - PUSH_MAX_AGE_MS);
    expect(await notifier.notify(event({ createdAt: edge }))).toBe(1);
    expect(send).toHaveBeenCalledTimes(2);
  });

  it.each([
    'booking.held',
    'booking.cancelled',
    'booking.expired',
    'booking.acknowledged',
    'booking.checked_in',
  ] as const)('bỏ qua sự kiện %s', async (type) => {
    const notifier = build();
    expect(await notifier.notify(event({ type }))).toBe(0);
    expect(send).not.toHaveBeenCalled();
    expect(calls).toHaveLength(0);
  });

  it('không có sender (chưa cấu hình FCM) thì không làm gì', async () => {
    const notifier = build(false);
    expect(await notifier.notify(event())).toBe(0);
    expect(calls).toHaveLength(0);
  });

  it('invalid_token: xoá đúng token hỏng, giữ token còn dùng', async () => {
    const notifier = build();
    expect(await notifier.notify(event())).toBe(1);
    const deletes = deletesByToken();
    expect(deletes).toHaveLength(1);
    expect(deletes[0].params).toEqual([[TOKEN_DEAD]]);
  });

  it('lỗi tạm (failed hoặc sender throw) không xoá token', async () => {
    results.set(TOKEN_OK, { outcome: 'failed', code: '503_UNAVAILABLE' });
    results.set(TOKEN_DEAD, new TypeError('boom'));
    const notifier = build();
    expect(await notifier.notify(event())).toBe(0);
    expect(deletesByToken()).toHaveLength(0);
    expect(logs.join('\n')).toContain('503_UNAVAILABLE x1');
    expect(logs.join('\n')).toContain('TypeError x1');
  });

  it('dọn token của phiên cũ lỗi thì đơn mới vẫn được báo', async () => {
    cleanupFails = true;
    expect(await build().notify(event())).toBe(1);
    expect(send).toHaveBeenCalledTimes(2);
  });

  it('đọc danh sách máy lỗi thoáng qua thì đọc lại, mỗi máy một thông báo', async () => {
    selectFailures = 2;
    results.set(TOKEN_DEAD, { outcome: 'sent' });
    expect(await build().notify(event())).toBe(2);
    expect(send).toHaveBeenCalledTimes(2);
    expect(logs.join()).not.toContain('SECRET');
  });

  it('đọc danh sách máy lỗi cả 3 lần thì thôi, không gửi', async () => {
    selectFailures = 3;
    await expect(build().notify(event())).rejects.toThrow('mat ket noi');
    expect(send).not.toHaveBeenCalled();
  });

  it('không có máy nào thì vẫn dọn token của phiên cũ', async () => {
    devices = [];
    expect(await build().notify(event())).toBe(0);
    expect(calls.at(-1)?.sql).toContain('USING staff_sessions');
  });

  it.each([
    '503_UNAVAILABLE',
    '401_UNAUTHENTICATED',
    'network_TypeError',
    'auth_500',
    'auth_TypeError',
  ])('lỗi tạm %s thì thử lại, chỉ với máy bị lỗi', async (code) => {
    devices = [device(TOKEN_OK), device(TOKEN_DEAD)];
    let failures = 2;
    send = vi.fn(async ({ token }: { token: string }) =>
      token === TOKEN_DEAD && failures-- > 0
        ? { outcome: 'failed', code }
        : { outcome: 'sent' },
    );
    expect(await build().notify(event())).toBe(2);
    expect(send).toHaveBeenCalledTimes(4);
  });

  it('lỗi tạm kéo dài thì dừng sau 3 lần', async () => {
    devices = [device(TOKEN_OK)];
    results.set(TOKEN_OK, { outcome: 'failed', code: '503_UNAVAILABLE' });
    expect(await build().notify(event())).toBe(0);
    expect(send).toHaveBeenCalledTimes(3);
  });

  it.each([
    '401_THIRD_PARTY_AUTH_ERROR',
    '429_QUOTA_EXCEEDED',
    '403_SENDER_ID_MISMATCH',
    'auth_400',
  ])('lỗi %s thì không thử lại', async (code) => {
    devices = [device(TOKEN_OK)];
    results.set(TOKEN_OK, { outcome: 'failed', code });
    expect(await build().notify(event())).toBe(0);
    expect(send).toHaveBeenCalledTimes(1);
  });

  it('máy không có quyền operateBookings không được gửi', async () => {
    devices = [device(TOKEN_OK), device(TOKEN_DEAD, 'accountant')];
    can = vi.fn(
      async (_p: unknown, _a: string, u: { role: string }) =>
        u.role !== 'accountant',
    );
    const notifier = build();
    expect(await notifier.notify(event())).toBe(1);
    expect(send).toHaveBeenCalledTimes(1);
    expect(send.mock.calls[0][0]).toEqual({
      token: TOKEN_OK,
      bookingId: BOOKING,
    });
  });

  it('log và nội dung gửi không chứa token, tên hay SĐT khách', async () => {
    const notifier = build();
    await notifier.notify(event());
    // Có log cảnh báo (vì một token hỏng) để phép kiểm bên dưới có ý nghĩa.
    expect(logs.some((l) => l.includes('xoa 1 token'))).toBe(true);
    const text = logs.join('\n');
    for (const secret of [TOKEN_OK, TOKEN_DEAD, PHONE, GUEST_NAME]) {
      expect(text).not.toContain(secret);
    }
    // Tin gửi FCM chỉ có token và id đơn.
    for (const [message] of send.mock.calls) {
      expect(Object.keys(message as object).sort()).toEqual([
        'bookingId',
        'token',
      ]);
    }
  });
});

describe('PushNotifier khi tắt máy chủ', () => {
  it('chờ lượt đang gửi xong, không cắt ngang', async () => {
    devices = [device(TOKEN_OK)];
    let finish!: () => void;
    let signal: AbortSignal | undefined;
    send = vi.fn(
      (_message: unknown, s: AbortSignal) =>
        new Promise<PushResult>((resolve) => {
          signal = s;
          finish = () => resolve({ outcome: 'sent' });
        }),
    );
    const notifier = build();
    notifier.dispatch(event());
    let closed = false;
    const closing = notifier.beforeApplicationShutdown().then(() => {
      closed = true;
    });
    await vi.waitFor(() => expect(send).toHaveBeenCalled());
    expect(closed).toBe(false);
    expect(signal?.aborted).toBe(false);
    finish();
    await closing;
    expect(closed).toBe(true);
  });
});
