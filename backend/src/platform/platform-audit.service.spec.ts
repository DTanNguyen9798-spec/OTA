import type pg from 'pg';
import { describe, expect, it, vi } from 'vitest';
import { PlatformAuditService } from './platform-audit.service.js';

function setup() {
  const txQuery = vi.fn().mockResolvedValue({ rows: [] });
  const tx = { query: txQuery } as unknown as pg.ClientBase;
  return { service: new PlatformAuditService(), tx, txQuery };
}

describe('PlatformAuditService', () => {
  describe('record', () => {
    it('ghi day du cac truong vao platform_audit_log qua tx', async () => {
      const { service, tx, txQuery } = setup();
      await service.record(tx, {
        actorId: 'p-1',
        action: 'area.updated',
        target: { type: 'area', id: 'a-1' },
        details: {
          oldName: 'Quan 1',
          newName: 'Q1',
          sortOrder: 2,
          flag: true,
          none: null,
        },
      });
      expect(txQuery).toHaveBeenCalledTimes(1);
      const [sql, params] = txQuery.mock.calls[0];
      expect(sql).toContain('INSERT INTO platform_audit_log');
      expect(params).toEqual([
        'p-1',
        'area.updated',
        'area',
        'a-1',
        JSON.stringify({
          oldName: 'Quan 1',
          newName: 'Q1',
          sortOrder: 2,
          flag: true,
          none: null,
        }),
      ]);
    });

    it('thieu target va details thi ghi null va {}', async () => {
      const { service, tx, txQuery } = setup();
      await service.record(tx, {
        actorId: null,
        action: 'platform_admin.granted',
      });
      expect(txQuery.mock.calls[0][1]).toEqual([
        null,
        'platform_admin.granted',
        null,
        null,
        '{}',
      ]);
    });

    it('chi ghi bang platform, khong dung audit_log cua khach san', async () => {
      const { service, tx, txQuery } = setup();
      await service.record(tx, { actorId: 'p-1', action: 'channel.created' });
      const sql = txQuery.mock.calls[0][0] as string;
      expect(sql).not.toMatch(/INTO audit_log\b/);
      expect(sql).not.toContain('hotel_id');
    });

    it('chi dung tx duoc truyen vao, moi lan goi mot cau lenh', async () => {
      const { service, tx, txQuery } = setup();
      await service.record(tx, { actorId: 'p-1', action: 'area.created' });
      await service.record(tx, { actorId: 'p-1', action: 'area.created' });
      expect(txQuery).toHaveBeenCalledTimes(2);
    });

    it('loi cua tx duoc nem ra de transaction rollback', async () => {
      const { service, tx, txQuery } = setup();
      txQuery.mockRejectedValueOnce(new Error('loi db'));
      await expect(
        service.record(tx, { actorId: 'p-1', action: 'area.created' }),
      ).rejects.toThrow('loi db');
    });
  });
});
