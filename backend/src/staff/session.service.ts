import { createHash, randomBytes } from 'node:crypto';
import { Injectable } from '@nestjs/common';
import pg from 'pg';
import { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from './staff.types.js';

export const SESSION_HOURS = 12;

const hashToken = (token: string) =>
  createHash('sha256').update(token).digest();

@Injectable()
export class SessionService {
  constructor(private readonly db: DatabaseService) {}

  /** Token chỉ xuất hiện ở đây một lần; database giữ bản băm. */
  async open(
    tx: pg.ClientBase,
    staffId: string,
  ): Promise<{ token: string; expiresAt: Date }> {
    const token = randomBytes(32).toString('base64url');
    const { rows } = await tx.query<{ expiresAt: Date }>(
      `INSERT INTO staff_sessions (staff_id, token_hash, expires_at)
       VALUES ($1, $2, now() + make_interval(hours => $3))
       RETURNING expires_at AS "expiresAt"`,
      [staffId, hashToken(token), SESSION_HOURS],
    );
    return { token, expiresAt: rows[0].expiresAt };
  }

  /**
   * null khi token sai, hết hạn, đã thu hồi hoặc nhân viên đã bị khoá. Đọc cả quyền được
   * cấp ở mỗi request: thu quyền có hiệu lực từ request kế tiếp, không cần đăng xuất.
   */
  async findUser(token: string): Promise<StaffUser | null> {
    const rows = await this.db.query<StaffUser>(
      `SELECT s.id, s.hotel_id AS "hotelId", s.code, s.display_name AS "displayName",
         s.role, s.must_change_password AS "mustChangePassword", ss.id AS "sessionId",
         ARRAY(SELECT sp.permission FROM staff_permissions sp
               WHERE sp.staff_id = s.id ORDER BY sp.permission) AS permissions
       FROM staff_sessions ss JOIN staff s ON s.id = ss.staff_id
       WHERE ss.token_hash = $1 AND ss.revoked_at IS NULL
         AND ss.expires_at > now() AND s.is_active`,
      [hashToken(token)],
    );
    return rows[0] ?? null;
  }

  /** Lọc ra các phiên còn dùng được, cùng điều kiện với `findUser`. */
  async findActiveIds(sessionIds: string[]): Promise<Set<string>> {
    const rows = await this.db.query<{ id: string }>(
      `SELECT ss.id FROM staff_sessions ss JOIN staff s ON s.id = ss.staff_id
       WHERE ss.id = ANY($1::uuid[]) AND ss.revoked_at IS NULL
         AND ss.expires_at > now() AND s.is_active`,
      [sessionIds],
    );
    return new Set(rows.map((row) => row.id));
  }

  async revoke(tx: pg.ClientBase, sessionId: string): Promise<boolean> {
    const { rowCount } = await tx.query(
      `UPDATE staff_sessions SET revoked_at = now()
       WHERE id = $1 AND revoked_at IS NULL`,
      [sessionId],
    );
    return rowCount === 1;
  }

  /** Trả về số phiên còn hiệu lực đã bị thu hồi. */
  async revokeAll(
    tx: pg.ClientBase,
    staffId: string,
    exceptSessionId?: string,
  ): Promise<number> {
    const { rowCount } = await tx.query(
      `UPDATE staff_sessions SET revoked_at = now()
       WHERE staff_id = $1 AND revoked_at IS NULL AND expires_at > now()
         AND id IS DISTINCT FROM $2::uuid`,
      [staffId, exceptSessionId ?? null],
    );
    return rowCount ?? 0;
  }
}
