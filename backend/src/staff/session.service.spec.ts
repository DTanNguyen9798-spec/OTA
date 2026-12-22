import { createHash } from 'node:crypto';
import { describe, expect, it, vi } from 'vitest';
import { SESSION_HOURS, SessionService } from './session.service.js';

const sha256 = (token: string) => createHash('sha256').update(token).digest();

function setup() {
  const dbQuery = vi.fn();
  const txQuery = vi.fn();
  const tx = { query: txQuery };
  const service = new SessionService({ query: dbQuery } as never);
  return { service, dbQuery, txQuery, tx };
}

describe('SessionService', () => {
  describe('open', () => {
    it('trả token một lần, database chỉ giữ bản băm và hạn 12 giờ', async () => {
      const { service, txQuery, tx } = setup();
      const expiresAt = new Date('2026-12-21T12:00:00Z');
      txQuery.mockResolvedValue({ rows: [{ expiresAt }] });

      const result = await service.open(tx as never, 'st-1');

      expect(result.expiresAt).toBe(expiresAt);
      expect(result.token).toMatch(/^[A-Za-z0-9_-]{43}$/);
      const [sql, params] = txQuery.mock.calls[0];
      expect(sql).toContain('INSERT INTO staff_sessions');
      expect(sql).toContain('make_interval(hours => $3)');
      expect(params[0]).toBe('st-1');
      expect(params[1]).toEqual(sha256(result.token));
      expect(params).not.toContain(result.token);
      expect(params[2]).toBe(SESSION_HOURS);
      expect(SESSION_HOURS).toBe(12);
    });

    it('mỗi lần mở là một token mới', async () => {
      const { service, txQuery, tx } = setup();
      txQuery.mockResolvedValue({ rows: [{ expiresAt: new Date() }] });
      const a = await service.open(tx as never, 'st-1');
      const b = await service.open(tx as never, 'st-1');
      expect(a.token).not.toBe(b.token);
    });
  });

  describe('findUser', () => {
    it('tra theo bản băm, chỉ nhận phiên chưa thu hồi, chưa hết hạn, nhân viên còn hoạt động', async () => {
      const { service, dbQuery } = setup();
      const user = { id: 'st-1', sessionId: 'ss-1', role: 'manager' };
      dbQuery.mockResolvedValue([user]);

      await expect(service.findUser('tok')).resolves.toBe(user);

      const [sql, params] = dbQuery.mock.calls[0];
      expect(params).toEqual([sha256('tok')]);
      expect(sql).toContain('ss.token_hash = $1');
      expect(sql).toContain('ss.revoked_at IS NULL');
      expect(sql).toContain('ss.expires_at > now()');
      expect(sql).toContain('s.is_active');
      // Quyền đọc lại ở mỗi request.
      expect(sql).toContain('staff_permissions');
    });

    it('token sai, hết hạn hoặc đã thu hồi (không có dòng) thì trả null', async () => {
      const { service, dbQuery } = setup();
      dbQuery.mockResolvedValue([]);
      await expect(service.findUser('het-han')).resolves.toBeNull();
    });
  });

  it('findActiveIds dùng cùng điều kiện còn hiệu lực và trả Set', async () => {
    const { service, dbQuery } = setup();
    dbQuery.mockResolvedValue([{ id: 'ss-1' }]);
    const ids = await service.findActiveIds(['ss-1', 'ss-2']);
    expect(ids).toEqual(new Set(['ss-1']));
    const [sql, params] = dbQuery.mock.calls[0];
    expect(params).toEqual([['ss-1', 'ss-2']]);
    expect(sql).toContain('ss.revoked_at IS NULL');
    expect(sql).toContain('ss.expires_at > now()');
    expect(sql).toContain('s.is_active');
  });

  describe('revoke', () => {
    it('thu hồi phiên còn mở thì true', async () => {
      const { service, txQuery, tx } = setup();
      txQuery.mockResolvedValue({ rowCount: 1 });
      await expect(service.revoke(tx as never, 'ss-1')).resolves.toBe(true);
      const [sql, params] = txQuery.mock.calls[0];
      expect(sql).toContain('SET revoked_at = now()');
      expect(sql).toContain('revoked_at IS NULL');
      expect(params).toEqual(['ss-1']);
    });

    it('phiên đã thu hồi trước đó thì false', async () => {
      const { service, txQuery, tx } = setup();
      txQuery.mockResolvedValue({ rowCount: 0 });
      await expect(service.revoke(tx as never, 'ss-1')).resolves.toBe(false);
    });
  });

  describe('hết hạn phiên (bổ sung)', () => {
    it('hạn tính bằng now() của database, không dùng giờ máy chủ Node', async () => {
      const { service, txQuery, tx } = setup();
      txQuery.mockResolvedValue({ rows: [{ expiresAt: new Date() }] });
      await service.open(tx as never, 'st-1');
      const [sql, params] = txQuery.mock.calls[0];
      expect(sql).toMatch(/now\(\s*\)\s*\+\s*make_interval\s*\(/i);
      expect(params.some((p: unknown) => p instanceof Date)).toBe(false);
    });

    it('findUser so hạn chặt (>): đúng thời điểm hết hạn là hết hiệu lực', async () => {
      const { service, dbQuery } = setup();
      dbQuery.mockResolvedValue([]);
      await service.findUser('tok');
      const [sql] = dbQuery.mock.calls[0];
      // Không phụ thuộc alias bảng hay khoảng trắng; vẫn bắt buộc so chặt với now().
      expect(sql).toMatch(/\bexpires_at\s*>\s*now\(\s*\)/i);
      expect(sql).not.toMatch(/\bexpires_at\s*>=\s*now\(\s*\)/i);
    });

    it('findActiveIds: không phiên nào còn hạn thì Set rỗng', async () => {
      const { service, dbQuery } = setup();
      dbQuery.mockResolvedValue([]);
      await expect(service.findActiveIds(['ss-1'])).resolves.toEqual(new Set());
    });

    it('findUser đọc lại quyền từ database mỗi lần: vừa thu thì lần sau rỗng', async () => {
      const { service, dbQuery } = setup();
      const base = { id: 'st-1', sessionId: 'ss-1', role: 'receptionist' };
      // Trạng thái database thay đổi giữa hai lần đọc: trước có quyền, sau khi thu thì hết.
      dbQuery
        .mockResolvedValueOnce([{ ...base, permissions: ['approve_payments'] }])
        .mockResolvedValueOnce([{ ...base, permissions: [] }]);

      const before = await service.findUser('tok');
      const after = await service.findUser('tok');

      expect(before?.permissions).toEqual(['approve_payments']);
      expect(after?.permissions).toEqual([]);
      // Không đệm kết quả: lần đọc sau vẫn chạy lại cùng câu SQL lấy quyền theo đúng nhân viên.
      expect(dbQuery).toHaveBeenCalledTimes(2);
      const [sqlBefore] = dbQuery.mock.calls[0];
      const [sqlAfter] = dbQuery.mock.calls[1];
      expect(sqlAfter).toBe(sqlBefore);
      expect(sqlAfter).toMatch(
        /FROM\s+staff_permissions\s+(\w+)\s+WHERE\s+\1\.staff_id\s*=\s*\w+\.id\s+ORDER\s+BY\s+\1\.permission/i,
      );
    });
  });

  describe('revokeAll', () => {
    it('giữ lại phiên được trừ ra và trả số phiên đã thu hồi', async () => {
      const { service, txQuery, tx } = setup();
      txQuery.mockResolvedValue({ rowCount: 3 });
      await expect(
        service.revokeAll(tx as never, 'st-1', 'ss-1'),
      ).resolves.toBe(3);
      const [sql, params] = txQuery.mock.calls[0];
      expect(sql).toContain('id IS DISTINCT FROM $2::uuid');
      expect(sql).toContain('expires_at > now()');
      expect(params).toEqual(['st-1', 'ss-1']);
    });

    it('không trừ phiên nào: chỉ thu phiên còn hạn, chưa thu hồi, trả đúng số dòng', async () => {
      const { service, txQuery, tx } = setup();
      txQuery.mockResolvedValue({ rowCount: 2 });
      await expect(service.revokeAll(tx as never, 'st-1')).resolves.toBe(2);
      const [sql, params] = txQuery.mock.calls[0];
      expect(sql).toMatch(/\bstaff_id\s*=\s*\$1\b/);
      expect(sql).toMatch(/\brevoked_at\s+IS\s+NULL\b/i);
      expect(sql).toMatch(/\bexpires_at\s*>\s*now\(\s*\)/i);
      expect(params).toEqual(['st-1', null]);
    });

    it('rowCount null coi như 0', async () => {
      const { service, txQuery, tx } = setup();
      txQuery.mockResolvedValue({ rowCount: null });
      await expect(service.revokeAll(tx as never, 'st-1')).resolves.toBe(0);
      expect(txQuery.mock.calls[0][1]).toEqual(['st-1', null]);
    });
  });
});
