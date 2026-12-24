import { Controller, Get, Injectable, Query } from '@nestjs/common';
import { Can } from '@nestjs/authorization';
import { DatabaseService } from '../database/database.service.js';
import { type AuditQuery, auditQuerySchema } from '../staff/staff.schemas.js';
import { PlatformAdminRoute } from './platform-admin.auth.js';
import { PlatformPolicy } from './platform.policy.js';

export interface PlatformAuditRecord {
  id: string;
  at: Date;
  action: string;
  /** null khi chạy lệnh trên máy chủ. */
  actorCode: string | null;
  targetType: string | null;
  targetId: string | null;
  details: Record<string, unknown>;
}

/** Chỉ đọc `platform_audit_log`. Không đọc `audit_log` của khách sạn. */
@Injectable()
export class PlatformAuditLogService {
  constructor(private readonly db: DatabaseService) {}

  /** Mới nhất trước. `before` là id của dòng cuối trang trước. */
  list(limit: number, before?: string): Promise<PlatformAuditRecord[]> {
    return this.db.query<PlatformAuditRecord>(
      `SELECT l.id, l.created_at AS at, l.action, p.code AS "actorCode",
         l.target_type AS "targetType", l.target_id AS "targetId", l.details
       FROM platform_audit_log l LEFT JOIN platform_admins p ON p.id = l.actor_id
       WHERE $1::bigint IS NULL OR l.id < $1
       ORDER BY l.id DESC LIMIT $2`,
      [before ?? null, limit],
    );
  }
}

/** Nhật ký quản trị toàn hệ thống cho web quản trị. */
@Controller('platform/audit-log')
@PlatformAdminRoute()
export class PlatformAuditController {
  constructor(private readonly auditLog: PlatformAuditLogService) {}

  @Get()
  @Can(PlatformPolicy, 'viewAuditLog')
  list(@Query({ schema: auditQuerySchema }) query: AuditQuery) {
    return this.auditLog.list(query.limit, query.before);
  }
}
