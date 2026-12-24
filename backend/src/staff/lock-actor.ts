import { UnauthorizedException } from '@nestjs/common';
import pg from 'pg';
import type { StaffPermission, StaffRole, StaffUser } from './staff.types.js';

/**
 * Gọi trong transaction, trước khi ghi việc cần quyền: giữ dòng nhân viên rồi đọc lại vai trò,
 * quyền duyệt và phiên, để người vừa bị khoá, hạ quyền hay thu quyền không làm nốt được.
 * `FOR SHARE` không chặn khoá ngoại trỏ tới dòng này (đơn, tiền, nhật ký đang ghi dở).
 * Hai việc cùng một người giữ chung được, không chờ nhau. Phải là khoá đầu tiên của
 * transaction: `StaffService` có thể giữ một nhân viên trong lúc chờ nhân viên khác.
 * Không khoá dòng phiên: tự đăng xuất xen vào sau hàm này thì lệnh đang chạy vẫn ghi xong.
 * Nơi gọi tự kiểm quyền trên kết quả trả về.
 */
export async function lockActor(
  tx: pg.ClientBase,
  actor: StaffUser,
): Promise<StaffUser> {
  // Khoá ở câu riêng: gộp vào câu dưới thì quyền và phiên được đọc trước khi chờ khoá. Câu dưới
  // có snapshot mới, lấy sau khi đã giữ khoá.
  await tx.query(
    'SELECT id FROM staff WHERE id = $1 AND hotel_id = $2 FOR SHARE',
    [actor.id, actor.hotelId],
  );
  const { rows } = await tx.query<{
    role: StaffRole;
    permissions: StaffPermission[];
  }>(
    `SELECT s.role,
       ARRAY(SELECT sp.permission FROM staff_permissions sp
             WHERE sp.staff_id = s.id ORDER BY sp.permission) AS permissions
     FROM staff s JOIN staff_sessions ss ON ss.staff_id = s.id
     WHERE s.id = $1 AND s.hotel_id = $2 AND s.is_active
       AND ss.id = $3 AND ss.revoked_at IS NULL AND ss.expires_at > clock_timestamp()`,
    [actor.id, actor.hotelId, actor.sessionId],
  );
  if (!rows[0]) {
    throw new UnauthorizedException('Phiên đăng nhập không hợp lệ');
  }
  return { ...actor, role: rows[0].role, permissions: rows[0].permissions };
}
