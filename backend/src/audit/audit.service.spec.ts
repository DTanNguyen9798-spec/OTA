import type pg from 'pg';
import { describe, expect, it, vi } from 'vitest';
import { AuditService } from './audit.service.js';

function setup() {
  const dbQuery = vi.fn();
  const db = { query: dbQuery };
  const txQuery = vi.fn().mockResolvedValue({ rows: [] });
  const tx = { query: txQuery } as unknown as pg.ClientBase;
  const service = new AuditService(db as never);
  return { service, dbQuery, txQuery, tx };
}

describe('AuditService', () => {
  describe('record', () => {
    it('ghi day du cac truong vao audit_log qua tx', async () => {
      const { service, tx, txQuery } = setup();
      await service.record(tx, {
        hotelId: 'h-1',
        actorId: 'a-1',
        action: 'room.locked',
        target: { type: 'room', id: 'r-1' },
        details: { reason: 'sua chua', count: 2, flag: true, none: null },
      });
      expect(txQuery).toHaveBeenCalledTimes(1);
      const [sql, params] = txQuery.mock.calls[0];
      expect(sql).toContain('INSERT INTO audit_log');
      expect(params).toEqual([
        'h-1',
        'a-1',
        'room.locked',
        'room',
        'r-1',
        JSON.stringify({
          reason: 'sua chua',
          count: 2,
          flag: true,
          none: null,
        }),
      ]);
    });

    it('thieu target va details thi ghi null va {}', async () => {
      const { service, tx, txQuery } = setup();
      await service.record(tx, {
        hotelId: 'h-1',
        actorId: null,
        action: 'auth.login_failed',
      });
      expect(txQuery.mock.calls[0][1]).toEqual([
        'h-1',
        null,
        'auth.login_failed',
        null,
        null,
        '{}',
      ]);
    });

    it('loi cua tx duoc nem ra de transaction rollback', async () => {
      const { service, tx, txQuery } = setup();
      txQuery.mockRejectedValueOnce(new Error('loi db'));
      await expect(
        service.record(tx, {
          hotelId: 'h-1',
          actorId: null,
          action: 'auth.logout',
        }),
      ).rejects.toThrow('loi db');
    });
  });

  describe('list', () => {
    it('tra ve dong tu db, khong co before thi truyen null', async () => {
      const { service, dbQuery } = setup();
      const row = {
        id: '5',
        action: 'auth.login',
        targetId: null,
        details: {},
      };
      dbQuery.mockResolvedValueOnce([row]);
      await expect(service.list('h-1', 20)).resolves.toEqual([
        { ...row, labels: {} },
      ]);
      // Không có id nào thì không tra thêm.
      expect(dbQuery).toHaveBeenCalledTimes(1);
      const [sql, params] = dbQuery.mock.calls[0];
      expect(sql).toContain('FROM audit_log');
      expect(sql).toContain('ORDER BY a.id DESC');
      expect(params).toEqual(['h-1', null, 20]);
    });

    it('co before thi truyen vao lam moc phan trang', async () => {
      const { service, dbQuery } = setup();
      dbQuery.mockResolvedValueOnce([]);
      await service.list('h-1', 10, '42');
      expect(dbQuery.mock.calls[0][1]).toEqual(['h-1', '42', 10]);
    });
  });
});
