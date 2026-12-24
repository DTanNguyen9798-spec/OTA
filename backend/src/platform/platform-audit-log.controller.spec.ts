import type { DatabaseService } from '../database/database.service.js';
import {
  PlatformAuditLogController,
  PlatformAuditLogService,
} from './platform-audit-log.controller.js';

function setup() {
  const rows = [{ id: '9' }];
  const query = vi
    .fn<(sql: string, params: unknown[]) => Promise<unknown[]>>()
    .mockResolvedValue(rows);
  const service = new PlatformAuditLogService({
    query,
  } as unknown as DatabaseService);
  return { controller: new PlatformAuditLogController(service), query, rows };
}

describe('PlatformAuditLogController', () => {
  it('trang đầu: không có mốc, trả nguyên các dòng', async () => {
    const { controller, query, rows } = setup();
    expect(await controller.list({ limit: 50 })).toBe(rows);
    expect(query.mock.calls[0][1]).toEqual([null, 50]);
  });

  it('trang sau: lấy các dòng cũ hơn mốc, mới nhất trước', async () => {
    const { controller, query } = setup();
    await controller.list({ limit: 20, before: '123' });
    const [sql, params] = query.mock.calls[0];
    expect(params).toEqual(['123', 20]);
    expect(sql).toContain('l.id < $1');
    expect(sql).toContain('ORDER BY l.id DESC');
  });

  it('không đọc details, tên quản trị viên, nhật ký khách sạn', async () => {
    const { controller, query } = setup();
    await controller.list({ limit: 50 });
    const sql = query.mock.calls[0][0];
    expect(sql).toContain('FROM platform_audit_log');
    expect(sql).not.toMatch(/details|display_name|\*|\baudit_log\b/);
  });
});
