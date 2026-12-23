import { BadRequestException, UnauthorizedException } from '@nestjs/common';
import { describe, expect, it, vi } from 'vitest';
import { AuthService, LOCK_MINUTES, MAX_ACCOUNT_ATTEMPTS, MAX_ATTEMPTS } from './auth.service.js';
import { loginSource } from './login-source.js';
import type { StaffUser } from './staff.types.js';

const PASSWORD = 'dung-mat-khau';
const IP = '203.0.113.7';
const HASH = `hash:${PASSWORD}`;
const login = { hotelCode: 'MAU', staffCode: 'LT01', password: PASSWORD };
const staffRow = {
  id: 'st-1',
  code: 'LT01',
  displayName: 'Le tan 1',
  role: 'receptionist',
  mustChangePassword: false,
};
const user: StaffUser = {
  id: 'st-1',
  hotelId: 'h-1',
  code: 'LT01',
  displayName: 'Le tan 1',
  role: 'receptionist',
  permissions: [],
  mustChangePassword: false,
  sessionId: 'ss-1',
};
const attempt = (isLast = false) => ({
  id: 'st-1',
  hotelId: 'h-1',
  passwordHash: HASH,
  isLast,
});

function setup() {
  const dbQuery = vi.fn();
  const txQuery = vi.fn();
  const tx = { query: txQuery };
  const db = {
    query: dbQuery,
    transaction: vi.fn((work: (t: typeof tx) => Promise<unknown>) => work(tx)),
  };
  // Hash giả nhưng so thật: chỉ đúng khi hash khớp mật khẩu.
  const passwords = {
    hash: vi.fn(async (pw: string) => `hash:${pw}`),
    verify: vi.fn(
      async (pw: string, hash: string | undefined) => hash === `hash:${pw}`,
    ),
  };
  const sessions = {
    open: vi.fn().mockResolvedValue({
      token: 'tok',
      expiresAt: new Date('2026-12-21T12:00:00Z'),
    }),
    revoke: vi.fn().mockResolvedValue(true),
    revokeAll: vi.fn().mockResolvedValue(2),
  };
  const audit = { record: vi.fn().mockResolvedValue(undefined) };
  const service = new AuthService(
    db as never,
    passwords as never,
    sessions as never,
    audit as never,
  );
  return { service, db, dbQuery, txQuery, tx, passwords, sessions, audit };
}

const actions = (audit: { record: ReturnType<typeof vi.fn> }) =>
  audit.record.mock.calls.map((call) => (call[1] as { action: string }).action);

async function failure(promise: Promise<unknown>) {
  const error = await promise.then(
    () => null,
    (e: unknown) => e,
  );
  expect(error).toBeInstanceOf(UnauthorizedException);
  return (error as Error).message;
}

describe('AuthService.login', () => {
  it('đúng mật khẩu: xoá bộ đếm, mở phiên trong transaction, ghi nhật ký', async () => {
    const { service, dbQuery, txQuery, tx, sessions, audit } = setup();
    dbQuery.mockResolvedValueOnce([{ id: 'st-1' }]);
    dbQuery.mockResolvedValueOnce([attempt()]);
    txQuery.mockResolvedValueOnce({ rows: [staffRow] });

    const result = await service.login(login, IP);

    expect(result).toEqual({
      token: 'tok',
      expiresAt: new Date('2026-12-21T12:00:00Z'),
      staff: staffRow,
    });
    expect(dbQuery.mock.calls[0][1]).toEqual(['MAU', 'LT01']);
    const [sql, params] = txQuery.mock.calls[0];
    expect(sql).toContain('is_active AND password_hash = $2');
    expect(params).toEqual(['st-1', HASH]);
    expect(txQuery.mock.calls[1]).toEqual([
      expect.stringContaining('staff_login_ok'),
      ['st-1', loginSource('st-1', IP)],
    ]);
    expect(sessions.open).toHaveBeenCalledWith(tx, 'st-1');
    expect(audit.record).toHaveBeenCalledWith(tx, {
      hotelId: 'h-1',
      actorId: 'st-1',
      action: 'auth.login',
    });
  });

  it('trừ lượt thử trước khi so mật khẩu, theo ngưỡng 5 lần, khoá 15 phút', async () => {
    const { service, dbQuery, txQuery } = setup();
    dbQuery.mockResolvedValueOnce([{ id: 'st-1' }]);
    dbQuery.mockResolvedValueOnce([attempt()]);
    txQuery.mockResolvedValueOnce({ rows: [staffRow] });
    await service.login(login, IP);

    expect(MAX_ATTEMPTS).toBe(5);
    expect(LOCK_MINUTES).toBe(15);
    const [sql, params] = dbQuery.mock.calls[1];
    expect(sql).toContain('staff_login_try');
    expect(params).toEqual([
      'st-1',
      loginSource('st-1', IP),
      MAX_ATTEMPTS,
      MAX_ACCOUNT_ATTEMPTS,
      LOCK_MINUTES,
    ]);
  });

  it('sai mật khẩu: từ chối, không mở phiên, ghi auth.login_failed', async () => {
    const { service, dbQuery, sessions, audit } = setup();
    dbQuery.mockResolvedValueOnce([{ id: 'st-1' }]);
    dbQuery.mockResolvedValueOnce([attempt()]);

    await failure(service.login({ ...login, password: 'sai' }, IP));

    expect(sessions.open).not.toHaveBeenCalled();
    expect(actions(audit)).toEqual(['auth.login_failed']);
    expect(audit.record.mock.calls[0][1]).toMatchObject({
      hotelId: 'h-1',
      actorId: null,
      target: { type: 'staff', id: 'st-1' },
    });
  });

  it('lần sai chạm ngưỡng thì ghi auth.locked', async () => {
    const { service, dbQuery, sessions, audit } = setup();
    dbQuery.mockResolvedValueOnce([{ id: 'st-1' }]);
    dbQuery.mockResolvedValueOnce([attempt(true)]);

    await failure(service.login({ ...login, password: 'sai' }, IP));

    expect(sessions.open).not.toHaveBeenCalled();
    expect(actions(audit)).toEqual(['auth.locked']);
  });

  it('đúng mật khẩu ở lần thử cuối vẫn đăng nhập được (bộ đếm được xoá)', async () => {
    const { service, dbQuery, txQuery, sessions } = setup();
    dbQuery.mockResolvedValueOnce([{ id: 'st-1' }]);
    dbQuery.mockResolvedValueOnce([attempt(true)]);
    txQuery.mockResolvedValueOnce({ rows: [staffRow] });

    await expect(service.login(login, IP)).resolves.toMatchObject({ token: 'tok' });
    expect(sessions.open).toHaveBeenCalledOnce();
  });

  it('đang tạm khoá: đúng mật khẩu cũng bị từ chối, không ghi nhật ký', async () => {
    const { service, dbQuery, passwords, sessions, audit } = setup();
    dbQuery.mockResolvedValueOnce([{ id: 'st-1' }]);
    dbQuery.mockResolvedValueOnce([]); // UPDATE không khớp do locked_until > now()

    await failure(service.login(login, IP));

    // Vẫn băm để thời gian trả lời không lộ trạng thái khoá.
    expect(passwords.verify).toHaveBeenCalledWith(PASSWORD, undefined);
    expect(sessions.open).not.toHaveBeenCalled();
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('mã không tồn tại: không chạm bộ đếm nhưng vẫn băm', async () => {
    const { service, dbQuery, passwords, audit } = setup();
    dbQuery.mockResolvedValueOnce([]);

    await failure(service.login(login, IP));

    expect(dbQuery).toHaveBeenCalledOnce();
    expect(passwords.verify).toHaveBeenCalledWith(PASSWORD, undefined);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('mọi lý do thất bại trả cùng một câu', async () => {
    const unknown = setup();
    unknown.dbQuery.mockResolvedValueOnce([]);
    const locked = setup();
    locked.dbQuery.mockResolvedValueOnce([{ id: 'st-1' }]);
    locked.dbQuery.mockResolvedValueOnce([]);
    const wrong = setup();
    wrong.dbQuery.mockResolvedValueOnce([{ id: 'st-1' }]);
    wrong.dbQuery.mockResolvedValueOnce([attempt(true)]);

    const messages = new Set([
      await failure(unknown.service.login(login, IP)),
      await failure(locked.service.login(login, IP)),
      await failure(wrong.service.login({ ...login, password: 'sai' }, IP)),
    ]);
    expect(messages.size).toBe(1);
    const [message] = messages;
    expect(message).not.toContain('LT01');
    expect(message).not.toContain('MAU');
  });

  it('tài khoản đã khoá (is_active = false): đúng mật khẩu cũng không đăng nhập được', async () => {
    const { service, dbQuery, txQuery, passwords, sessions, audit } = setup();
    // staff_login_try lọc is_active, e2e kiểm với database thật.
    const isActive = false;
    dbQuery.mockImplementation(async (sql: string) => {
      if (sql.includes('JOIN hotels')) return [{ id: 'st-1' }];
      if (sql.includes('staff_login_try')) return isActive ? [attempt()] : [];
      throw new Error(`SQL chưa được giả trong test: ${sql}`);
    });
    txQuery.mockImplementation(async (sql: string) => ({
      rows: !isActive && /\bAND is_active\b/.test(sql) ? [] : [staffRow],
    }));

    const message = await failure(service.login(login, IP));

    expect(passwords.verify).toHaveBeenCalledWith(PASSWORD, undefined);
    expect(sessions.open).not.toHaveBeenCalled();
    expect(audit.record).not.toHaveBeenCalled();
    // Cùng câu với sai mật khẩu: không lộ tài khoản đã bị khoá.
    const wrong = setup();
    wrong.dbQuery.mockResolvedValueOnce([{ id: 'st-1' }]);
    wrong.dbQuery.mockResolvedValueOnce([attempt()]);
    expect(await failure(wrong.service.login({ ...login, password: 'sai' }, IP))).toBe(message);
  });

  it('mật khẩu vừa bị đặt lại hoặc tài khoản vừa bị khoá giữa chừng: không mở phiên', async () => {
    const { service, dbQuery, txQuery, sessions, audit } = setup();
    dbQuery.mockResolvedValueOnce([{ id: 'st-1' }]);
    dbQuery.mockResolvedValueOnce([attempt()]);
    txQuery.mockResolvedValueOnce({ rows: [] });

    await failure(service.login(login, IP));

    expect(sessions.open).not.toHaveBeenCalled();
    expect(audit.record).not.toHaveBeenCalled();
  });
});

describe('AuthService.logout', () => {
  it('thu hồi phiên hiện tại và ghi nhật ký', async () => {
    const { service, tx, sessions, audit } = setup();
    await service.logout(user);
    expect(sessions.revoke).toHaveBeenCalledWith(tx, 'ss-1');
    expect(audit.record).toHaveBeenCalledWith(tx, {
      hotelId: 'h-1',
      actorId: 'st-1',
      action: 'auth.logout',
    });
  });

  it('phiên đã thu hồi rồi thì không ghi nhật ký lần nữa', async () => {
    const { service, sessions, audit } = setup();
    sessions.revoke.mockResolvedValueOnce(false);
    await service.logout(user);
    expect(audit.record).not.toHaveBeenCalled();
  });
});

describe('AuthService.changePassword', () => {
  it('mật khẩu mới trùng mật khẩu cũ thì từ chối trước khi chạm database', async () => {
    const { service, dbQuery } = setup();
    await expect(
      service.changePassword(user, {
        currentPassword: PASSWORD,
        newPassword: PASSWORD,
      }, IP),
    ).rejects.toThrow(BadRequestException);
    expect(dbQuery).not.toHaveBeenCalled();
  });

  it('mật khẩu mới chứa mã nhân viên (không phân biệt hoa thường) thì từ chối', async () => {
    const { service, dbQuery } = setup();
    await expect(
      service.changePassword(user, {
        currentPassword: PASSWORD,
        newPassword: 'abc-lt01-xyz',
      }, IP),
    ).rejects.toThrow(BadRequestException);
    expect(dbQuery).not.toHaveBeenCalled();
  });

  it('sai mật khẩu hiện tại: trừ lượt, ghi auth.password_change_failed, không đổi', async () => {
    const { service, dbQuery, txQuery, passwords, sessions, audit } = setup();
    dbQuery.mockResolvedValueOnce([attempt()]);

    await expect(
      service.changePassword(user, {
        currentPassword: 'sai',
        newPassword: 'mat-khau-moi',
      }, IP),
    ).rejects.toThrow(BadRequestException);

    expect(dbQuery.mock.calls[0][1]).toEqual([
      'st-1',
      loginSource('st-1', IP),
      MAX_ATTEMPTS,
      MAX_ACCOUNT_ATTEMPTS,
      LOCK_MINUTES,
    ]);
    expect(passwords.hash).not.toHaveBeenCalled();
    expect(txQuery).not.toHaveBeenCalled();
    expect(sessions.revokeAll).not.toHaveBeenCalled();
    expect(actions(audit)).toEqual(['auth.password_change_failed']);
    expect(audit.record.mock.calls[0][1]).toMatchObject({ actorId: 'st-1' });
  });

  it('đang tạm khoá thì không đổi được dù đúng mật khẩu', async () => {
    const { service, dbQuery, passwords } = setup();
    dbQuery.mockResolvedValueOnce([]);
    await expect(
      service.changePassword(user, {
        currentPassword: PASSWORD,
        newPassword: 'mat-khau-moi',
      }, IP),
    ).rejects.toThrow(BadRequestException);
    expect(passwords.hash).not.toHaveBeenCalled();
  });

  it('đúng: lưu hash mới, giữ phiên đang dùng, đăng xuất các máy khác', async () => {
    const { service, dbQuery, txQuery, tx, sessions, audit } = setup();
    dbQuery.mockResolvedValueOnce([attempt()]);
    txQuery.mockResolvedValueOnce({ rowCount: 1 });

    await service.changePassword(user, {
      currentPassword: PASSWORD,
      newPassword: 'mat-khau-moi',
    }, IP);

    const [sql, params] = txQuery.mock.calls[0];
    expect(sql).toContain('must_change_password = false');
    expect(sql).toContain('password_hash = $2');
    expect(params).toEqual(['st-1', HASH, 'hash:mat-khau-moi']);
    expect(sessions.revokeAll).toHaveBeenCalledWith(tx, 'st-1', 'ss-1');
    expect(actions(audit)).toEqual(['auth.password_changed']);
  });

  it('hash đổi giữa chừng (rowCount 0): báo lỗi, không đăng xuất máy khác', async () => {
    const { service, dbQuery, txQuery, sessions, audit } = setup();
    dbQuery.mockResolvedValueOnce([attempt()]);
    txQuery.mockResolvedValueOnce({ rowCount: 0 });

    await expect(
      service.changePassword(user, {
        currentPassword: PASSWORD,
        newPassword: 'mat-khau-moi',
      }, IP),
    ).rejects.toThrow(BadRequestException);
    expect(sessions.revokeAll).not.toHaveBeenCalled();
    expect(audit.record).not.toHaveBeenCalled();
  });
});
