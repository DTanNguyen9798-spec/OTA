import {
  ConflictException,
  ForbiddenException,
  NotFoundException,
  UnauthorizedException,
} from '@nestjs/common';
import pg from 'pg';
import { describe, expect, it, vi } from 'vitest';
import { StaffPolicy } from './staff.policy.js';
import { StaffService, type StaffAccount } from './staff.service.js';
import type { StaffPermission, StaffRole, StaffUser } from './staff.types.js';

const actorOf = (role: StaffRole): StaffUser => ({
  id: 'actor',
  hotelId: 'h-1',
  code: 'QL01',
  displayName: 'Nguoi thao tac',
  role,
  permissions: [],
  mustChangePassword: false,
  sessionId: 'ss-actor',
});

const accountOf = (
  role: StaffRole,
  over: Partial<StaffAccount> = {},
): StaffAccount => ({
  id: 'target',
  code: 'LT02',
  displayName: 'Nhan vien',
  role,
  isActive: true,
  mustChangePassword: false,
  permissions: [],
  ...over,
});

interface Options {
  /** Vai trò đọc lại trong database; null = phiên đã thu hồi hoặc tài khoản đã khoá. */
  dbRole?: StaffRole | null;
  /** Người bị thao tác; null = không có trong khách sạn này. */
  target?: StaffAccount | null;
  /** Khách sạn của người bị thao tác (người thao tác luôn ở h-1). */
  targetHotel?: string;
  revokedPermissions?: StaffPermission[];
  /** Mật khẩu tạm gần nhất của người bị thao tác do Chủ đặt; mặc định có. */
  passwordByOwner?: boolean;
  /** provisionOwner: khách sạn tìm được theo mã; null = không có. */
  hotel?: { id: string } | null;
  /** provisionOwner: tài khoản đang mang mã nhân viên; null = chưa có. */
  existing?: { id: string; role: StaffRole; isActive: boolean } | null;
}

/**
 * Giả transaction: trả kết quả theo câu SQL, ghi lại để kiểm. Câu nào không khớp thì ném
 * lỗi, để SQL bị sửa sai không âm thầm pass.
 */
function setup(actorRole: StaffRole, opts: Options = {}) {
  const dbRole = opts.dbRole === undefined ? actorRole : opts.dbRole;
  const target = opts.target === undefined ? accountOf('receptionist') : opts.target;
  const targetHotel = opts.targetHotel ?? 'h-1';
  // Quyền duyệt đang có của người bị thao tác, đổi theo INSERT/DELETE.
  const granted = new Set<StaffPermission>(target?.permissions ?? []);
  const txQuery = vi.fn(async (sql: string, params: unknown[] = []) => {
    if (sql.includes('ORDER BY id FOR NO KEY UPDATE')) return { rows: [] };
    if (sql.includes('JOIN staff_sessions')) {
      return { rows: dbRole ? [{ role: dbRole, permissions: [] }] : [] };
    }
    if (sql.includes('WHERE id = $1 AND hotel_id = $2')) {
      const found = target && params[0] === target.id && params[1] === targetHotel;
      return { rows: found ? [target] : [] };
    }
    if (sql.includes('SELECT password_by_owner')) {
      return { rows: [{ byOwner: opts.passwordByOwner ?? true }] };
    }
    if (sql.trimEnd().endsWith('FROM staff WHERE id = $1')) {
      const found = target && params[0] === target.id;
      return { rows: found ? [{ ...target, permissions: [...granted].sort() }] : [] };
    }
    if (sql.includes('SET password_hash = $2, must_change_password = true')) {
      return { rows: [], rowCount: params[0] === target?.id || params[0] === opts.existing?.id ? 1 : 0 };
    }
    if (sql.includes('DELETE FROM staff_login_counters')) return { rows: [] };
    if (sql.includes('UPDATE hotels SET code')) return { rows: [], rowCount: 0 };
    if (sql.includes('SELECT id FROM hotels WHERE code = $1')) {
      const hotel = opts.hotel === undefined ? { id: 'h-1' } : opts.hotel;
      return { rows: hotel ? [hotel] : [] };
    }
    if (sql.includes('FROM staff WHERE hotel_id = $1 AND code = $2 FOR UPDATE')) {
      return { rows: opts.existing ? [opts.existing] : [] };
    }
    if (sql.includes('UPDATE staff SET is_active = true WHERE id = $1')) {
      return { rows: [], rowCount: 1 };
    }
    if (sql.includes("VALUES ($1, $2, $3, 'owner', $4) RETURNING id")) {
      return { rows: [{ id: 'new-owner' }] };
    }
    if (sql.includes('INSERT INTO staff (')) {
      return {
        rows: [accountOf(params[3] as StaffRole, { id: 'new', code: params[1] as string })],
      };
    }
    if (sql.includes('RETURNING permission')) {
      // Thu hết quyền: xoá thật khỏi trạng thái giả để UPDATE ... RETURNING đọc lại đúng.
      const perms = opts.revokedPermissions ?? [...granted];
      granted.clear();
      return { rows: perms.map((permission) => ({ permission })) };
    }
    if (sql.includes('UPDATE staff SET display_name')) {
      const [, displayName, role, isActive] = params as [
        string,
        string | null,
        StaffRole | null,
        boolean | null,
      ];
      return {
        rows: [
          {
            ...target!,
            displayName: displayName ?? target!.displayName,
            role: role ?? target!.role,
            isActive: isActive ?? target!.isActive,
            // Quyền lấy từ trạng thái giả hiện tại, không lấy bản sẵn của target.
            permissions: [...granted].sort(),
          },
        ],
      };
    }
    if (sql.includes('INSERT INTO staff_permissions')) {
      const permission = params[2] as StaffPermission;
      const added = params[0] === target?.id && !granted.has(permission);
      if (added) granted.add(permission);
      return { rows: [], rowCount: added ? 1 : 0 };
    }
    if (sql.includes('DELETE FROM staff_permissions WHERE staff_id = $1 AND permission = $2')) {
      const removed = params[0] === target?.id && granted.delete(params[1] as StaffPermission);
      return { rows: [], rowCount: removed ? 1 : 0 };
    }
    throw new Error(`SQL chưa được giả trong test: ${sql}`);
  });
  const tx = { query: txQuery };
  const db = {
    query: vi.fn(),
    transaction: vi.fn((work: (t: typeof tx) => Promise<unknown>) => work(tx)),
  };
  const passwords = { hash: vi.fn(async (pw: string) => `hash:${pw}`) };
  const sessions = { revokeAll: vi.fn().mockResolvedValue(2) };
  const audit = { record: vi.fn().mockResolvedValue(undefined) };
  // Chạy StaffPolicy thật; chỉ giả phần ném lỗi của thư viện.
  const authorization = {
    authorize: vi.fn(
      async (
        Policy: typeof StaffPolicy,
        ability: string,
        user: StaffUser,
        ...args: unknown[]
      ) => {
        const policy = new Policy() as unknown as Record<
          string,
          (...a: unknown[]) => boolean
        >;
        if (!policy[ability](user, ...args)) throw new ForbiddenException();
      },
    ),
  };
  const service = new StaffService(
    db as never,
    passwords as never,
    sessions as never,
    audit as never,
    authorization as never,
  );
  const sqls = () => txQuery.mock.calls.map((call) => call[0]);
  return { service, txQuery, tx, passwords, sessions, audit, authorization, sqls };
}

const actions = (audit: { record: ReturnType<typeof vi.fn> }) =>
  audit.record.mock.calls.map((call) => (call[1] as { action: string }).action);

describe('StaffService.create', () => {
  it('chủ tạo quản lý: trả mật khẩu tạm một lần, database chỉ giữ hash', async () => {
    const { service, passwords, audit, txQuery } = setup('owner');
    const result = await service.create(actorOf('owner'), {
      code: 'QL02',
      displayName: 'Quan ly',
      role: 'manager',
    });
    expect(result.temporaryPassword).toMatch(/^[a-hjkmnp-z2-9]{12}$/);
    expect(passwords.hash).toHaveBeenCalledWith(result.temporaryPassword);
    const insert = txQuery.mock.calls.find((c) => c[0].includes('INSERT INTO staff ('))!;
    expect(insert[1]).toContain(`hash:${result.temporaryPassword}`);
    expect(insert[1]).not.toContain(result.temporaryPassword);
    expect(insert[1]?.[0]).toBe('h-1');
    expect(actions(audit)).toEqual(['staff.created']);
  });

  it('quản lý tạo lễ tân được, tạo quản lý hay chủ thì bị chặn', async () => {
    const ok = setup('manager');
    await expect(
      ok.service.create(actorOf('manager'), {
        code: 'LT03',
        displayName: 'Le tan',
        role: 'receptionist',
      }),
    ).resolves.toBeDefined();

    for (const role of ['manager', 'owner', 'accountant'] as const) {
      const denied = setup('manager');
      await expect(
        denied.service.create(actorOf('manager'), {
          code: 'X01',
          displayName: 'X',
          role,
        }),
      ).rejects.toThrow(ForbiddenException);
      expect(denied.sqls().some((s) => s.includes('INSERT INTO staff ('))).toBe(false);
      expect(denied.audit.record).not.toHaveBeenCalled();
    }
  });

  it('đọc lại vai trò trong transaction: chủ vừa bị hạ xuống lễ tân không tạo được', async () => {
    const { service, sqls } = setup('owner', { dbRole: 'receptionist' });
    await expect(
      service.create(actorOf('owner'), {
        code: 'LT03',
        displayName: 'Le tan',
        role: 'receptionist',
      }),
    ).rejects.toThrow(ForbiddenException);
    expect(sqls().some((s) => s.includes('INSERT INTO staff ('))).toBe(false);
  });

  it('phiên đã thu hồi hoặc tài khoản đã khoá thì Unauthorized', async () => {
    const { service } = setup('owner', { dbRole: null });
    await expect(
      service.create(actorOf('owner'), {
        code: 'LT03',
        displayName: 'Le tan',
        role: 'receptionist',
      }),
    ).rejects.toThrow(UnauthorizedException);
  });

  it('lockActor kiểm đúng phiên đang dùng', async () => {
    const { service, txQuery } = setup('owner');
    await service.create(actorOf('owner'), {
      code: 'LT03',
      displayName: 'Le tan',
      role: 'receptionist',
    });
    const check = txQuery.mock.calls.find((c) => c[0].includes('JOIN staff_sessions'))!;
    expect(check[0]).toContain('s.is_active');
    expect(check[0]).toContain('ss.revoked_at IS NULL');
    expect(check[1]).toEqual(['actor', 'ss-actor']);
  });

  it('lockActor loại phiên đã hết hạn', async () => {
    const { service, txQuery } = setup('owner');
    await service.create(actorOf('owner'), {
      code: 'LT03',
      displayName: 'Le tan',
      role: 'receptionist',
    });
    const check = txQuery.mock.calls.find((c) => c[0].includes('JOIN staff_sessions'))!;
    expect(check[0]).toMatch(/\bexpires_at\s*>\s*clock_timestamp\(\s*\)/i);
  });

  it('trùng mã nhân viên thì Conflict', async () => {
    const { service, txQuery } = setup('owner');
    const err = new pg.DatabaseError('dup', 0, 'error');
    err.constraint = 'staff_hotel_code_key';
    const route = txQuery.getMockImplementation()!;
    txQuery.mockImplementation(async (sql: string, params?: unknown[]) => {
      if (sql.includes('INSERT INTO staff (')) throw err;
      return route(sql, params);
    });
    await expect(
      service.create(actorOf('owner'), {
        code: 'LT02',
        displayName: 'Le tan',
        role: 'receptionist',
      }),
    ).rejects.toThrow(ConflictException);
  });
});

describe('StaffService.update', () => {
  it('không tự sửa tài khoản của mình', async () => {
    const { service } = setup('owner', {
      target: accountOf('owner', { id: 'actor' }),
    });
    await expect(
      service.update(actorOf('owner'), 'actor', { isActive: false }),
    ).rejects.toThrow(ForbiddenException);
  });

  it('người của khách sạn khác coi như không tồn tại', async () => {
    const { service, txQuery } = setup('owner', { target: null });
    await expect(
      service.update(actorOf('owner'), 'target', { displayName: 'X' }),
    ).rejects.toThrow(NotFoundException);
    const find = txQuery.mock.calls.find((c) =>
      c[0].includes('WHERE id = $1 AND hotel_id = $2'),
    )!;
    expect(find[1]).toEqual(['target', 'h-1']);
  });

  it('quản lý không sửa được quản lý khác, cũng không nâng lễ tân lên quản lý', async () => {
    const peer = setup('manager', { target: accountOf('manager') });
    await expect(
      peer.service.update(actorOf('manager'), 'target', { displayName: 'X' }),
    ).rejects.toThrow(ForbiddenException);

    const promote = setup('manager');
    await expect(
      promote.service.update(actorOf('manager'), 'target', { role: 'manager' }),
    ).rejects.toThrow(ForbiddenException);
    expect(promote.sessions.revokeAll).not.toHaveBeenCalled();
  });

  it('lễ tân và kế toán không sửa được ai', async () => {
    for (const role of ['receptionist', 'accountant'] as const) {
      const { service } = setup(role);
      await expect(
        service.update(actorOf(role), 'target', { displayName: 'X' }),
      ).rejects.toThrow(ForbiddenException);
    }
  });

  it('đổi vai trò: thu quyền duyệt, đăng xuất mọi máy, ghi nhật ký', async () => {
    const { service, tx, sessions, audit } = setup('owner', {
      target: accountOf('receptionist', { permissions: ['approve_payments'] }),
    });
    const updated = await service.update(actorOf('owner'), 'target', {
      role: 'accountant',
    });
    expect(updated.role).toBe('accountant');
    // RETURNING đọc sau khi thu: quyền cũ không còn.
    expect(updated.permissions).toEqual([]);
    expect(sessions.revokeAll).toHaveBeenCalledWith(tx, 'target');
    expect(audit.record.mock.calls[0][1]).toMatchObject({
      action: 'staff.updated',
      details: {
        fromRole: 'receptionist',
        toRole: 'accountant',
        permissionsRevoked: 'approve_payments',
      },
    });
  });

  it('khoá tài khoản: thu quyền và đăng xuất mọi máy', async () => {
    const { service, tx, sessions, sqls, audit } = setup('owner');
    await service.update(actorOf('owner'), 'target', { isActive: false });
    expect(sqls().some((s) => s.includes('RETURNING permission'))).toBe(true);
    expect(sessions.revokeAll).toHaveBeenCalledWith(tx, 'target');
    expect(audit.record.mock.calls[0][1]).toMatchObject({
      details: { isActive: false },
    });
  });

  it('chỉ đổi tên: giữ phiên và quyền', async () => {
    const { service, sessions, sqls, audit } = setup('manager');
    await service.update(actorOf('manager'), 'target', { displayName: 'Ten moi' });
    expect(sessions.revokeAll).not.toHaveBeenCalled();
    expect(sqls().some((s) => s.includes('RETURNING permission'))).toBe(false);
    expect(audit.record.mock.calls[0][1]).toMatchObject({
      details: { displayNameChanged: true },
    });
  });
});

describe('StaffService.setPermission', () => {
  it('chỉ chủ cấp quyền duyệt', async () => {
    for (const role of ['manager', 'receptionist', 'accountant'] as const) {
      const { service, audit } = setup(role);
      await expect(
        service.setPermission(actorOf(role), 'target', 'approve_payments', true),
      ).rejects.toThrow(ForbiddenException);
      expect(audit.record).not.toHaveBeenCalled();
    }
  });

  it('chủ vừa bị hạ quyền thì không cấp tiếp được', async () => {
    const { service } = setup('owner', { dbRole: 'manager' });
    await expect(
      service.setPermission(actorOf('owner'), 'target', 'approve_payments', true),
    ).rejects.toThrow(ForbiddenException);
  });

  it('không cấp cho chủ khác, không cấp cho tài khoản đang khoá', async () => {
    const owner = setup('owner', { target: accountOf('owner') });
    await expect(
      owner.service.setPermission(actorOf('owner'), 'target', 'approve_payments', true),
    ).rejects.toThrow(ConflictException);

    const inactive = setup('owner', {
      target: accountOf('receptionist', { isActive: false }),
    });
    await expect(
      inactive.service.setPermission(
        actorOf('owner'),
        'target',
        'approve_payments',
        true,
      ),
    ).rejects.toThrow(ConflictException);
  });

  it('cấp mới thì ghi nhật ký, cấp lại lần nữa thì không', async () => {
    const first = setup('owner');
    const result = await first.service.setPermission(
      actorOf('owner'),
      'target',
      'approve_payments',
      true,
    );
    expect(result).toMatchObject({ id: 'target', permissions: ['approve_payments'] });
    const insert = first.txQuery.mock.calls.find((c) =>
      c[0].includes('INSERT INTO staff_permissions'),
    )!;
    expect(insert[1]).toEqual(['target', 'h-1', 'approve_payments', 'actor']);
    expect(actions(first.audit)).toEqual(['staff.permission_granted']);

    const again = setup('owner', {
      target: accountOf('receptionist', { permissions: ['approve_payments'] }),
    });
    await expect(
      again.service.setPermission(actorOf('owner'), 'target', 'approve_payments', true),
    ).resolves.toMatchObject({ permissions: ['approve_payments'] });
    expect(again.audit.record).not.toHaveBeenCalled();
  });

  it('mật khẩu tạm không do Chủ đặt: không cấp mới, quyền đã có thì không đòi', async () => {
    const { service, audit } = setup('owner', { passwordByOwner: false });
    await expect(
      service.setPermission(actorOf('owner'), 'target', 'approve_payments', true),
    ).rejects.toMatchObject({
      response: { errorCode: 'owner_password_reset_required' },
    });
    expect(audit.record).not.toHaveBeenCalled();

    const had = setup('owner', {
      passwordByOwner: false,
      target: accountOf('receptionist', { permissions: ['approve_payments'] }),
    });
    await had.service.setPermission(actorOf('owner'), 'target', 'approve_payments', true);
    expect(had.audit.record).not.toHaveBeenCalled();
  });

  it('thu quyền thì ghi staff.permission_revoked và trả danh sách đã thu', async () => {
    const { service, audit } = setup('owner', {
      target: accountOf('receptionist', { permissions: ['approve_payments'] }),
    });
    await expect(
      service.setPermission(actorOf('owner'), 'target', 'approve_payments', false),
    ).resolves.toMatchObject({ id: 'target', permissions: [] });
    expect(actions(audit)).toEqual(['staff.permission_revoked']);
  });

  it('thu quyền chưa từng cấp thì không ghi nhật ký', async () => {
    const { service, audit } = setup('owner');
    await service.setPermission(actorOf('owner'), 'target', 'approve_payments', false);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('người của khách sạn khác: NotFound, không chạm quyền', async () => {
    const { service, sqls, audit } = setup('owner', { targetHotel: 'h-2' });
    await expect(
      service.setPermission(actorOf('owner'), 'target', 'approve_payments', true),
    ).rejects.toThrow(NotFoundException);
    expect(sqls().some((s) => s.includes('INSERT INTO staff_permissions'))).toBe(false);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('không tự cấp quyền cho mình', async () => {
    const { service, sqls } = setup('owner', {
      target: accountOf('owner', { id: 'actor' }),
    });
    await expect(
      service.setPermission(actorOf('owner'), 'actor', 'approve_payments', true),
    ).rejects.toThrow(ForbiddenException);
    expect(sqls().some((s) => s.includes('INSERT INTO staff_permissions'))).toBe(false);
  });

  it('phiên đã thu hồi thì Unauthorized, không chạm quyền', async () => {
    const { service, sqls, audit } = setup('owner', { dbRole: null });
    await expect(
      service.setPermission(actorOf('owner'), 'target', 'approve_payments', true),
    ).rejects.toThrow(UnauthorizedException);
    expect(sqls().some((s) => s.includes('INSERT INTO staff_permissions'))).toBe(false);
    expect(audit.record).not.toHaveBeenCalled();
  });
});

describe('StaffService: thu quyền duyệt (bổ sung)', () => {
  const hasSql = (s: ReturnType<typeof setup>, part: string) =>
    s.sqls().some((q) => q.includes(part));

  it('gửi lại đúng vai trò cũ: không thu quyền, không đăng xuất, không ghi fromRole', async () => {
    const s = setup('owner', {
      target: accountOf('receptionist', { permissions: ['approve_payments'] }),
    });
    const updated = await s.service.update(actorOf('owner'), 'target', {
      role: 'receptionist',
    });
    // Mock UPDATE đọc trạng thái quyền giả: nếu code lỡ thu thì danh sách này rỗng.
    expect(updated.permissions).toEqual(['approve_payments']);
    expect(hasSql(s, 'RETURNING permission')).toBe(false);
    expect(s.sessions.revokeAll).not.toHaveBeenCalled();
    const details = (s.audit.record.mock.calls[0][1] as { details: object }).details;
    expect(details).not.toHaveProperty('fromRole');
    expect(details).not.toHaveProperty('permissionsRevoked');
  });

  it('thu nhiều quyền: nhật ký nối bằng dấu phẩy theo thứ tự chữ cái', async () => {
    const s = setup('owner', {
      revokedPermissions: ['approve_payments', 'approve_channel_bookings'],
    });
    await s.service.update(actorOf('owner'), 'target', { isActive: false });
    expect(s.audit.record.mock.calls[0][1]).toMatchObject({
      details: {
        isActive: false,
        permissionsRevoked: 'approve_channel_bookings,approve_payments',
      },
    });
  });

  it('thu quyền chạy trước UPDATE staff (để RETURNING trả đúng quyền còn lại)', async () => {
    const s = setup('owner');
    await s.service.update(actorOf('owner'), 'target', { role: 'accountant' });
    const order = s.sqls();
    const del = order.findIndex((q) => q.includes('RETURNING permission'));
    const upd = order.findIndex((q) => q.includes('UPDATE staff SET display_name'));
    expect(del).toBeGreaterThanOrEqual(0);
    expect(del).toBeLessThan(upd);
    const call = s.txQuery.mock.calls[del];
    expect(call[1]).toEqual(['target']);
  });

  it('khoá tài khoản vốn đã khoá: không thu quyền lại, vẫn đăng xuất mọi máy', async () => {
    const s = setup('owner', {
      target: accountOf('receptionist', { isActive: false }),
    });
    await s.service.update(actorOf('owner'), 'target', { isActive: false });
    expect(hasSql(s, 'RETURNING permission')).toBe(false);
    expect(s.sessions.revokeAll).toHaveBeenCalledWith(s.tx, 'target');
    const details = (s.audit.record.mock.calls[0][1] as { details: object }).details;
    expect(details).not.toHaveProperty('isActive');
    expect(details).not.toHaveProperty('permissionsRevoked');
  });

  it('mở khoá tài khoản: không thu quyền, không đăng xuất', async () => {
    const s = setup('owner', {
      target: accountOf('receptionist', { isActive: false }),
    });
    await s.service.update(actorOf('owner'), 'target', { isActive: true });
    expect(hasSql(s, 'RETURNING permission')).toBe(false);
    expect(s.sessions.revokeAll).not.toHaveBeenCalled();
    expect(s.audit.record.mock.calls[0][1]).toMatchObject({
      details: { isActive: true },
    });
  });

  it('thu quyền qua setPermission có hiệu lực ngay, không đăng xuất người bị thu', async () => {
    const s = setup('owner', {
      target: accountOf('receptionist', { permissions: ['approve_payments'] }),
    });
    const result = await s.service.setPermission(
      actorOf('owner'),
      'target',
      'approve_payments',
      false,
    );
    expect(s.sessions.revokeAll).not.toHaveBeenCalled();
    const order = s.sqls();
    const delAt = order.findIndex((q) =>
      q.includes('DELETE FROM staff_permissions WHERE staff_id = $1 AND permission = $2'),
    );
    const readAt = order.findIndex((q) => q.trimEnd().endsWith('FROM staff WHERE id = $1'));
    expect(delAt).toBeGreaterThanOrEqual(0);
    expect(s.txQuery.mock.calls[delAt][1]).toEqual(['target', 'approve_payments']);
    // Đọc lại sau DELETE, trên trạng thái giả đã đổi thật (trước đó có approve_payments).
    expect(readAt).toBeGreaterThan(delAt);
    expect(result.permissions).toEqual([]);
    expect(s.audit.record.mock.calls[0][1]).toMatchObject({
      action: 'staff.permission_revoked',
      target: { type: 'staff', id: 'target' },
      details: { permission: 'approve_payments' },
    });
  });

  it('tài khoản đang khoá vẫn thu quyền được (chỉ cấp mới bị chặn)', async () => {
    const s = setup('owner', {
      target: accountOf('receptionist', {
        isActive: false,
        permissions: ['approve_payments'],
      }),
    });
    await expect(
      s.service.setPermission(actorOf('owner'), 'target', 'approve_payments', false),
    ).resolves.toMatchObject({ permissions: [] });
    expect(actions(s.audit)).toEqual(['staff.permission_revoked']);
  });

  it('chỉ chủ thu quyền: quản lý, lễ tân, kế toán bị chặn, không chạm bảng quyền', async () => {
    for (const role of ['manager', 'receptionist', 'accountant'] as const) {
      const s = setup(role, {
        target: accountOf('receptionist', { permissions: ['approve_payments'] }),
      });
      await expect(
        s.service.setPermission(actorOf(role), 'target', 'approve_payments', false),
      ).rejects.toThrow(ForbiddenException);
      expect(hasSql(s, 'DELETE FROM staff_permissions')).toBe(false);
      expect(s.audit.record).not.toHaveBeenCalled();
    }
  });

  it('chủ có phiên đã thu hồi thì không thu quyền được', async () => {
    const s = setup('owner', {
      dbRole: null,
      target: accountOf('receptionist', { permissions: ['approve_payments'] }),
    });
    await expect(
      s.service.setPermission(actorOf('owner'), 'target', 'approve_payments', false),
    ).rejects.toThrow(UnauthorizedException);
    expect(hasSql(s, 'DELETE FROM staff_permissions')).toBe(false);
  });
});

describe('StaffService.resetPassword / revokeSessions', () => {
  it('đặt lại mật khẩu: bắt đổi mật khẩu, gỡ khoá tạm, đăng xuất mọi máy', async () => {
    const { service, txQuery, tx, sessions, audit } = setup('manager');
    const { temporaryPassword } = await service.resetPassword(
      actorOf('manager'),
      'target',
    );
    const update = txQuery.mock.calls.find((c) =>
      c[0].includes('SET password_hash = $2'),
    )!;
    expect(
      txQuery.mock.calls.some(
        (c) => c[0].includes('DELETE FROM staff_login_counters') && c[1]?.[0] === 'target',
      ),
    ).toBe(true);
    expect(update[1]).toEqual([
      'target',
      `hash:${temporaryPassword}`,
      false,
    ]);
    expect(sessions.revokeAll).toHaveBeenCalledWith(tx, 'target');
    expect(actions(audit)).toEqual(['staff.password_reset']);
  });

  it('quản lý đặt lại mật khẩu: thu mọi quyền duyệt, ghi vào nhật ký', async () => {
    const s = setup('manager', {
      revokedPermissions: ['approve_payments', 'approve_channel_bookings'],
    });
    await s.service.resetPassword(actorOf('manager'), 'target');
    const del = s.txQuery.mock.calls.find((c) => c[0].includes('RETURNING permission'))!;
    expect(del[1]).toEqual(['target']);
    expect(s.audit.record.mock.calls[0]).toEqual([
      s.tx,
      expect.objectContaining({
        action: 'staff.password_reset',
        details: {
          permissionsRevoked: 'approve_channel_bookings,approve_payments',
        },
      }),
    ]);
  });

  it('chủ đặt lại mật khẩu: giữ quyền duyệt', async () => {
    const s = setup('owner', {
      target: accountOf('receptionist', { permissions: ['approve_payments'] }),
    });
    await s.service.resetPassword(actorOf('owner'), 'target');
    expect(s.sqls().some((q) => q.includes('staff_permissions WHERE staff_id = $1 RETURNING'))).toBe(false);
    expect(s.audit.record.mock.calls[0][1]).not.toHaveProperty('details');
  });

  it('chủ vừa bị hạ xuống quản lý đặt lại mật khẩu thì vẫn thu quyền', async () => {
    const s = setup('owner', {
      dbRole: 'manager',
      target: accountOf('receptionist', { permissions: ['approve_payments'] }),
    });
    await s.service.resetPassword(actorOf('owner'), 'target');
    expect(s.audit.record.mock.calls[0][1]).toMatchObject({
      details: { permissionsRevoked: 'approve_payments' },
    });
  });

  type Op = 'resetPassword' | 'revokeSessions';
  const ops: Op[] = ['resetPassword', 'revokeSessions'];
  const run = (s: ReturnType<typeof setup>, op: Op, role: StaffRole, id = 'target') =>
    op === 'resetPassword'
      ? s.service.resetPassword(actorOf(role), id)
      : s.service.revokeSessions(actorOf(role), id);
  const untouched = (s: ReturnType<typeof setup>) => {
    expect(s.sqls().some((q) => q.includes('SET password_hash'))).toBe(false);
    expect(s.sessions.revokeAll).not.toHaveBeenCalled();
    expect(s.audit.record).not.toHaveBeenCalled();
  };

  for (const op of ops) {
    it(`${op}: người của khách sạn khác thì NotFound, không chạm gì`, async () => {
      const s = setup('owner', { targetHotel: 'h-2' });
      await expect(run(s, op, 'owner')).rejects.toThrow(NotFoundException);
      const find = s.txQuery.mock.calls.find((c) =>
        c[0].includes('WHERE id = $1 AND hotel_id = $2'),
      )!;
      expect(find[1]).toEqual(['target', 'h-1']);
      untouched(s);
    });

    it(`${op}: không tự làm cho chính mình`, async () => {
      const s = setup('owner', { target: accountOf('owner', { id: 'actor' }) });
      await expect(run(s, op, 'owner', 'actor')).rejects.toThrow(ForbiddenException);
      untouched(s);
    });

    it(`${op}: phiên đã thu hồi thì Unauthorized`, async () => {
      const s = setup('owner', { dbRole: null });
      await expect(run(s, op, 'owner')).rejects.toThrow(UnauthorizedException);
      untouched(s);
    });

    it(`${op}: quản lý không làm được với quản lý khác`, async () => {
      const s = setup('manager', { target: accountOf('manager') });
      await expect(run(s, op, 'manager')).rejects.toThrow(ForbiddenException);
      untouched(s);
    });
  }

  it('quản lý không đặt lại mật khẩu của chủ', async () => {
    const { service, sessions } = setup('manager', { target: accountOf('owner') });
    await expect(
      service.resetPassword(actorOf('manager'), 'target'),
    ).rejects.toThrow(ForbiddenException);
    expect(sessions.revokeAll).not.toHaveBeenCalled();
  });

  it('thu hồi phiên: trả số phiên đã thu hồi và ghi nhật ký', async () => {
    const { service, tx, sessions, audit } = setup('owner');
    await expect(
      service.revokeSessions(actorOf('owner'), 'target'),
    ).resolves.toEqual({ revoked: 2 });
    expect(sessions.revokeAll).toHaveBeenCalledWith(tx, 'target');
    expect(audit.record.mock.calls[0][1]).toMatchObject({
      action: 'staff.sessions_revoked',
      details: { revoked: 2 },
    });
  });

  it('lễ tân không thu hồi phiên của người khác', async () => {
    const { service, sessions } = setup('receptionist');
    await expect(
      service.revokeSessions(actorOf('receptionist'), 'target'),
    ).rejects.toThrow(ForbiddenException);
    expect(sessions.revokeAll).not.toHaveBeenCalled();
  });
});

describe('StaffService.provisionOwner', () => {
  const input = { hotelCode: 'MAU', staffCode: 'CHU01', displayName: 'Chu' };

  it('mã đã thuộc nhân viên không phải chủ: Conflict, không đặt lại mật khẩu', async () => {
    for (const role of ['manager', 'receptionist', 'accountant'] as const) {
      const s = setup('owner', {
        existing: { id: 'st-x', role, isActive: true },
      });
      await expect(s.service.provisionOwner(input)).rejects.toThrow(ConflictException);
      const find = s.txQuery.mock.calls.find((c) =>
        c[0].includes('AND code = $2 FOR UPDATE'),
      )!;
      expect(find[1]).toEqual(['h-1', 'CHU01']);
      expect(s.sqls().some((q) => q.includes('SET password_hash'))).toBe(false);
      expect(s.sqls().some((q) => q.includes('SET is_active = true'))).toBe(false);
      expect(s.sqls().some((q) => q.includes('INSERT INTO staff ('))).toBe(false);
      expect(s.sessions.revokeAll).not.toHaveBeenCalled();
      expect(s.audit.record).not.toHaveBeenCalled();
    }
  });

  it('chủ đã có (đang khoá): mở khoá, đặt mật khẩu tạm, đăng xuất mọi máy', async () => {
    const s = setup('owner', {
      existing: { id: 'st-owner', role: 'owner', isActive: false },
    });
    const { temporaryPassword, created } = await s.service.provisionOwner(input);
    expect(created).toBe(false);
    const update = s.txQuery.mock.calls.find((c) => c[0].includes('SET password_hash'))!;
    expect(update[1]).toEqual(['st-owner', `hash:${temporaryPassword}`, true]);
    expect(s.sessions.revokeAll).toHaveBeenCalledWith(s.tx, 'st-owner');
    expect(s.audit.record.mock.calls[0][1]).toMatchObject({
      hotelId: 'h-1',
      actorId: null,
      action: 'staff.password_reset',
      target: { type: 'staff', id: 'st-owner' },
      details: { source: 'server_command', isActive: true },
    });
  });

  it('chưa có: tạo chủ mới, database chỉ giữ hash', async () => {
    const s = setup('owner', { existing: null });
    const { temporaryPassword, created } = await s.service.provisionOwner(input);
    expect(created).toBe(true);
    const insert = s.txQuery.mock.calls.find((c) => c[0].includes('INSERT INTO staff ('))!;
    expect(insert[1]).toEqual(['h-1', 'CHU01', 'Chu', `hash:${temporaryPassword}`]);
    expect(actions(s.audit)).toEqual(['staff.created']);
  });

  it('không có khách sạn mang mã này: NotFound', async () => {
    const s = setup('owner', { hotel: null });
    await expect(s.service.provisionOwner(input)).rejects.toThrow(NotFoundException);
    expect(s.audit.record).not.toHaveBeenCalled();
  });
});
