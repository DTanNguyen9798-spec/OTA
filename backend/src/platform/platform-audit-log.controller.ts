import { Controller, Get, Header, Injectable, Query } from '@nestjs/common';
import { Can } from '@nestjs/authorization';
import { DatabaseService } from '../database/database.service.js';
import { type AuditQuery, auditQuerySchema } from '../staff/staff.schemas.js';
import { PlatformAdminRoute } from './platform-admin.auth.js';
import { PlatformPolicy } from './platform.policy.js';

/**
 * Một dòng nhật ký hệ thống. Cố ý không có `details`: trong đó có địa chỉ email người gửi
 * của kênh, mã đơn. Cần thêm trường nào thì chọn từng trường, không trả cả cột.
 */
export interface PlatformAuditRecord {
  id: string;
  at: Date;
  action: string;
  /** null khi chạy lệnh trên máy chủ. */
  actorCode: string | null;
  targetType: string | null;
  targetId: string | null;
}

@Injectable()
export class PlatformAuditLogService {
  constructor(private readonly db: DatabaseService) {}

  /** Mới nhất trước. `before` là id của dòng cuối trang trước. */
  async list(limit: number, before?: string): Promise<PlatformAuditRecord[]> {
    return this.db.query<PlatformAuditRecord>(
      `SELECT l.id, l.created_at AS at, l.action, p.code AS "actorCode",
         l.target_type AS "targetType", l.target_id AS "targetId"
       FROM platform_audit_log l LEFT JOIN platform_admins p ON p.id = l.actor_id
       WHERE $1::bigint IS NULL OR l.id < $1
       ORDER BY l.id DESC LIMIT $2`,
      [before ?? null, limit],
    );
  }
}

/** Đọc nhật ký quản trị hệ thống (`platform_audit_log`). Chỉ đọc. */
@Controller('platform/audit-log')
@PlatformAdminRoute()
export class PlatformAuditLogController {
  constructor(private readonly log: PlatformAuditLogService) {}

  @Get()
  @Header('Cache-Control', 'no-store')
  @Can(PlatformPolicy, 'viewPlatformAuditLog')
  list(@Query({ schema: auditQuerySchema }) query: AuditQuery) {
    return this.log.list(query.limit, query.before);
  }
}
