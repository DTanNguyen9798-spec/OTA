import { describe, expect, it, vi } from 'vitest';
import type { DatabaseService } from '../database/database.service.js';
import {
  PlatformAuditController,
  PlatformAuditLogService,
} from './platform-audit.controller.js';

function setup(rows: unknown[] = []) {
  const query = vi.fn().mockResolvedValue(rows);
  const service = new PlatformAuditLogService({
    query,
  } as unknown as DatabaseService);
  return { controller: new PlatformAuditController(service), query };
}

describe('PlatformAuditController', () => {
  it('trang đầu: không có mốc, trả nguyên các dòng', async () => {
    const rows = [{ id: '9', action: 'area.created', actorCode: 'QTHT' }];
    const { controller, query } = setup(rows);
    await expect(controller.list({ limit: 50 })).resolves.toEqual(rows);
    expect(query.mock.calls[0][1]).toEqual([null, 50]);
  });

  it('trang sau: truyền mốc và số dòng bằng tham số, mới nhất trước', async () => {
    const { controller, query } = setup();
    await controller.list({ limit: 2, before: '9' });
    const [sql, params] = query.mock.calls[0] as [string, unknown[]];
    expect(params).toEqual(['9', 2]);
    expect(sql).toContain('l.id < $1');
    expect(sql).toContain('ORDER BY l.id DESC LIMIT $2');
  });

  it('chỉ đọc nhật ký hệ thống, không đụng nhật ký khách sạn hay bảng khách', async () => {
    const { controller, query } = setup();
    await controller.list({ limit: 50 });
    const sql = query.mock.calls[0][0] as string;
    const tables = [...sql.matchAll(/\b(?:FROM|JOIN)\s+(\w+)/g)].map(
      (m) => m[1],
    );
    expect(tables).toEqual(['platform_audit_log', 'platform_admins']);
    expect(sql).not.toMatch(/\b(INSERT|UPDATE|DELETE)\b/);
  });
});
