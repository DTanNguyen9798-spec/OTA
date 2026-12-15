import { createHash, randomBytes } from 'node:crypto';
import { Injectable } from '@nestjs/common';
import pg from 'pg';
import { DatabaseService } from '../database/database.service.js';
import type { PlatformAdmin } from './platform.types.js';

export const PLATFORM_SESSION_HOURS = 12;

/** Tiền tố để người vận hành nhận ra token quản trị hệ thống, không mang ý nghĩa bảo mật. */
const PREFIX = 'pa_';

const hashToken = (token: string) =>
  createHash('sha256').update(token).digest();

/** Phiên quản trị hệ thống, bảng riêng `platform_admin_sessions`. */
@Injectable()
export class PlatformSessionService {
  constructor(private readonly db: DatabaseService) {}

  /** Token chỉ xuất hiện ở đây một lần; database giữ bản băm. */
  async open(
    tx: pg.ClientBase,
    adminId: string,
  ): Promise<{ token: string; expiresAt: Date }> {
    const token = PREFIX + randomBytes(32).toString('base64url');
    const { rows } = await tx.query<{ expiresAt: Date }>(
      `INSERT INTO platform_admin_sessions (admin_id, token_hash, expires_at)
       VALUES ($1, $2, now() + make_interval(hours => $3))
       RETURNING expires_at AS "expiresAt"`,
      [adminId, hashToken(token), PLATFORM_SESSION_HOURS],
    );
    return { token, expiresAt: rows[0].expiresAt };
  }

  /** null khi token sai, hết hạn, đã thu hồi hoặc người này đã thôi quyền. */
  async findAdmin(token: string): Promise<PlatformAdmin | null> {
    if (!token.startsWith(PREFIX)) return null;
    const rows = await this.db.query<PlatformAdmin>(
      `SELECT 'platform_admin' AS kind, a.id, a.code,
         a.display_name AS "displayName", ps.id AS "sessionId"
       FROM platform_admin_sessions ps JOIN platform_admins a ON a.id = ps.admin_id
       WHERE ps.token_hash = $1 AND ps.revoked_at IS NULL
         AND ps.expires_at > now() AND a.is_active`,
      [hashToken(token)],
    );
    return rows[0] ?? null;
  }

  /** Trả về số phiên còn hiệu lực đã bị thu hồi. */
  async revokeAll(tx: pg.ClientBase, adminId: string): Promise<number> {
    const { rowCount } = await tx.query(
      `UPDATE platform_admin_sessions SET revoked_at = now()
       WHERE admin_id = $1 AND revoked_at IS NULL AND expires_at > now()`,
      [adminId],
    );
    return rowCount ?? 0;
  }
}
