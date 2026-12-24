import { UnauthorizedException } from '@nestjs/common';
import pg from 'pg';
import type { PlatformAdmin } from './platform.types.js';

/**
 * Giữ dòng quản trị hệ thống: `platform:admin grant`/`revoke` của người này phải chờ, hoặc
 * mình chờ lệnh đó xong. `FOR SHARE` nên hai việc cùng một người không chờ nhau, và khoá
 * ngoại của nhật ký (`platform_audit_log.actor_id`) trỏ tới dòng này không phải chờ thêm.
 * Phải là khoá đầu tiên của transaction, cùng thứ tự với grant/revoke (người, rồi phiên).
 */
export async function lockPlatformAdminRow(
  tx: pg.ClientBase,
  adminId: string,
): Promise<void> {
  await tx.query('SELECT 1 FROM platform_admins WHERE id = $1 FOR SHARE', [
    adminId,
  ]);
}

/**
 * Như `lockActor` của nhân viên khách sạn: gọi đầu mỗi transaction ghi của route
 * `/platform/...`, để người vừa bị thôi quyền hay thu hồi phiên không làm nốt được.
 * Không khoá dòng phiên: tự đăng xuất xen vào sau hàm này thì lệnh đang chạy vẫn ghi xong.
 * Quản trị hệ thống không chia vai trò nên không cần kiểm lại `PlatformPolicy`.
 */
export async function lockPlatformActor(
  tx: pg.ClientBase,
  actor: PlatformAdmin,
): Promise<void> {
  await lockPlatformAdminRow(tx, actor.id);
  // Câu riêng, sau khi đã giữ khoá: gộp vào câu trên thì phiên được đọc trước lúc chờ.
  const { rows } = await tx.query(
    `SELECT 1 FROM platform_admins a JOIN platform_admin_sessions ps ON ps.admin_id = a.id
     WHERE a.id = $1 AND a.is_active
       AND ps.id = $2 AND ps.revoked_at IS NULL AND ps.expires_at > clock_timestamp()`,
    [actor.id, actor.sessionId],
  );
  if (!rows[0]) {
    throw new UnauthorizedException('Phiên đăng nhập không hợp lệ');
  }
}
