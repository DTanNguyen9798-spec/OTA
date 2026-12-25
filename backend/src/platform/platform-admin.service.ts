import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import { PlatformAuditService } from './platform-audit.service.js';
import { PlatformSessionService } from './platform-session.service.js';
import type { CreateHotel, GrantPlatformAdmin } from './platform.schemas.js';

/** Chỉ lệnh chạy trên máy chủ gọi tới (`npm run platform:admin`), không có API. */
@Injectable()
export class PlatformAdminService {
  constructor(
    private readonly db: DatabaseService,
    private readonly sessions: PlatformSessionService,
    private readonly audit: PlatformAuditService,
  ) {}

  /**
   * Tạo (hoặc bật lại) quyền quản trị hệ thống và cấp một phiên mới. Phiên cũ của người này
   * bị thu hồi: mỗi lúc chỉ một token còn dùng được.
   */
  grant(
    input: Omit<GrantPlatformAdmin, 'command'>,
  ): Promise<{ token: string; expiresAt: Date; created: boolean }> {
    return this.db.transaction(async (tx) => {
      const { rows: found } = await tx.query<{ id: string; isActive: boolean }>(
        `SELECT id, is_active AS "isActive" FROM platform_admins
         WHERE code = $1 FOR UPDATE`,
        [input.code],
      );
      let adminId = found[0]?.id;
      if (adminId) {
        await tx.query(
          `UPDATE platform_admins SET is_active = true, display_name = $2
           WHERE id = $1`,
          [adminId, input.displayName],
        );
      } else {
        const { rows } = await tx.query<{ id: string }>(
          `INSERT INTO platform_admins (code, display_name) VALUES ($1, $2)
           RETURNING id`,
          [input.code, input.displayName],
        );
        adminId = rows[0].id;
      }
      const sessionsRevoked = await this.sessions.revokeAll(tx, adminId);
      const session = await this.sessions.open(tx, adminId);
      await this.audit.record(tx, {
        actorId: null,
        action: 'platform_admin.granted',
        target: { type: 'platform_admin', id: adminId },
        details: {
          source: 'server_command',
          created: !found[0],
          ...(found[0] && !found[0].isActive && { isActive: true }),
          ...(sessionsRevoked > 0 && { sessionsRevoked }),
        },
      });
      return { ...session, created: !found[0] };
    });
  }

  /** Thôi quyền và đăng xuất mọi phiên. */
  revoke(code: string): Promise<{ sessionsRevoked: number }> {
    return this.db.transaction(async (tx) => {
      const { rows } = await tx.query<{ id: string }>(
        `UPDATE platform_admins SET is_active = false WHERE code = $1
         RETURNING id`,
        [code],
      );
      const adminId = rows[0]?.id;
      if (!adminId) {
        throw new NotFoundException('Không có quản trị hệ thống mang mã này');
      }
      const sessionsRevoked = await this.sessions.revokeAll(tx, adminId);
      await this.audit.record(tx, {
        actorId: null,
        action: 'platform_admin.revoked',
        target: { type: 'platform_admin', id: adminId },
        details: { source: 'server_command', sessionsRevoked },
      });
      return { sessionsRevoked };
    });
  }

  /**
   * Tạo khách sạn mới, chỉ gồm mã và tên. Chưa gán khu vực nên chưa hiện trên app Khách;
   * các cột khác theo mặc định của database. Trùng mã thì báo lỗi, không sửa dòng đang có.
   */
  createHotel(input: Pick<CreateHotel, 'code' | 'name'>): Promise<void> {
    return this.db.transaction(async (tx) => {
      const { rows } = await tx.query<{ id: string }>(
        `INSERT INTO hotels (code, name) VALUES ($1, $2)
         ON CONFLICT (code) DO NOTHING
         RETURNING id`,
        [input.code, input.name],
      );
      const hotelId = rows[0]?.id;
      if (!hotelId) {
        throw new ConflictException(`Mã khách sạn ${input.code} đã tồn tại`);
      }
      await this.audit.record(tx, {
        actorId: null,
        action: 'hotel.created',
        target: { type: 'hotel', id: hotelId },
        details: {
          source: 'server_command',
          code: input.code,
          name: input.name,
        },
      });
    });
  }
}
