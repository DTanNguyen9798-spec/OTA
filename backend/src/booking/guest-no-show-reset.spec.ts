import { HttpException } from '@nestjs/common';
import type { DatabaseService } from '../database/database.service.js';
import type { PlatformAuditService } from '../platform/platform-audit.service.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import { NO_SHOW_COUNT } from './guest-no-show.js';
import {
  GuestNoShowResetService,
  unblockGuestDeviceSchema,
} from './guest-no-show-reset.js';

const admin: PlatformAdmin = {
  kind: 'platform_admin',
  id: 'admin-1',
  code: 'QTHT',
  displayName: 'Quản trị',
  sessionId: 's',
};
const DEVICE = Buffer.alloc(32, 7);
const RESET_AT = new Date('2026-12-19T03:00:00Z');

/** `tx.query` giả: trả theo câu SQL, ghi lại mọi câu đã chạy. */
function setup(booking: { id: string; device: Buffer | null } | null) {
  const sql: string[] = [];
  const query = vi.fn((text: string, params?: unknown[]) => {
    sql.push(text);
    if (text === NO_SHOW_COUNT) {
      expect(params).toEqual([DEVICE, 90]);
      return Promise.resolve({ rows: [{ n: 3 }] });
    }
    if (text.includes('FROM bookings')) {
      return Promise.resolve({ rows: booking ? [booking] : [] });
    }
    if (text.includes('INSERT INTO guest_no_show_resets')) {
      expect(params).toEqual([DEVICE, admin.id]);
      return Promise.resolve({ rows: [{ resetAt: RESET_AT }] });
    }
    return Promise.resolve({ rows: [] });
  });
  const tx = { query };
  const db = {
    transaction: vi.fn((work: (t: typeof tx) => Promise<unknown>) => work(tx)),
  };
  const record = vi.fn(() => Promise.resolve());
  const service = new GuestNoShowResetService(
    db as unknown as DatabaseService,
    { record } as unknown as PlatformAuditService,
  );
  return { service, sql, query, record };
}

const input = { hotelCode: 'KSA', bookingCode: 'ABC234' };

async function failure(promise: Promise<unknown>) {
  const error = (await promise.then(
    () => {
      throw new Error('Phải lỗi');
    },
    (e: unknown) => e,
  )) as HttpException;
  expect(error).toBeInstanceOf(HttpException);
  return {
    status: error.getStatus(),
    errorCode: (error.getResponse() as { errorCode?: string }).errorCode,
  };
}

describe('GuestNoShowResetService.reset', () => {
  it('đơn từ app: dời mốc của đúng máy đó, ghi nhật ký chỉ có id đơn', async () => {
    const { service, sql, query, record } = setup({ id: 'b1', device: DEVICE });

    await expect(service.reset(admin, input)).resolves.toEqual({
      bookingId: 'b1',
      noShows: 3,
      resetAt: RESET_AT,
    });

    expect(query.mock.calls[0][1]).toEqual(['KSA', 'ABC234']);
    // Khoá theo máy như lúc giữ chỗ, đếm lượt rồi mới ghi mốc.
    const lock = sql.findIndex((s) => s.includes('pg_advisory_xact_lock'));
    const count = sql.indexOf(NO_SHOW_COUNT);
    const insert = sql.findIndex((s) =>
      s.includes('INSERT INTO guest_no_show_resets'),
    );
    expect(lock).toBeGreaterThan(-1);
    expect(count).toBeGreaterThan(lock);
    expect(insert).toBeGreaterThan(count);
    // Không đụng lượt no_show hay bảng tiền.
    expect(sql.some((s) => /UPDATE\s+booking_rooms|UPDATE\s+bookings/i.test(s))).toBe(
      false,
    );
    expect(sql[insert]).toMatch(/ON CONFLICT \(device_hash\) DO UPDATE/);

    expect(record).toHaveBeenCalledTimes(1);
    const entry = (record.mock.calls[0] as unknown[])[1];
    expect(entry).toEqual({
      actorId: 'admin-1',
      action: 'guest_device.no_show_reset',
      target: { type: 'booking', id: 'b1' },
      details: { bookingCode: 'ABC234', noShows: 3 },
    });
    // Không lộ mã băm máy trong nhật ký.
    expect(JSON.stringify(entry)).not.toContain(DEVICE.toString('hex'));
  });

  it('không có đơn với mã khách sạn + mã đơn đó thì 404, không ghi gì', async () => {
    const { service, sql, record } = setup(null);
    expect(await failure(service.reset(admin, input))).toEqual({
      status: 404,
      errorCode: 'booking_not_found',
    });
    expect(sql.some((s) => s.includes('INSERT'))).toBe(false);
    expect(record).not.toHaveBeenCalled();
  });

  it('đơn không từ app (không có mã máy) thì 409, không ghi gì', async () => {
    const { service, sql, record } = setup({ id: 'b2', device: null });
    expect(await failure(service.reset(admin, input))).toEqual({
      status: 409,
      errorCode: 'not_guest_app_booking',
    });
    expect(sql.some((s) => s.includes('INSERT'))).toBe(false);
    expect(record).not.toHaveBeenCalled();
  });
});

describe('NO_SHOW_COUNT', () => {
  it('bỏ qua lượt có giờ hẹn từ mốc mở khoá trở về trước', () => {
    expect(NO_SHOW_COUNT).toMatch(
      /GREATEST\([\s\S]*guest_no_show_resets[\s\S]*device_hash = \$1/,
    );
  });
});

describe('unblockGuestDeviceSchema', () => {
  it('chuẩn hoá chữ hoa và khoảng trắng', () => {
    expect(
      unblockGuestDeviceSchema.parse({
        hotelCode: ' ksa ',
        bookingCode: 'abc234',
      }),
    ).toEqual({ hotelCode: 'KSA', bookingCode: 'ABC234' });
  });

  it.each([
    ['thiếu mã đơn', { hotelCode: 'KSA' }],
    ['mã đơn có ký tự dễ nhầm', { hotelCode: 'KSA', bookingCode: 'ABC1O0' }],
    ['mã đơn sai độ dài', { hotelCode: 'KSA', bookingCode: 'ABC23' }],
    ['mã khách sạn sai', { hotelCode: '1A', bookingCode: 'ABC234' }],
    ['gửi mã máy', { hotelCode: 'KSA', bookingCode: 'ABC234', device: 'x' }],
    ['gửi id đơn', { bookingId: 'b1' }],
  ])('từ chối %s', (_, body) => {
    expect(unblockGuestDeviceSchema.safeParse(body).success).toBe(false);
  });
});
