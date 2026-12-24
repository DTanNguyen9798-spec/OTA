import { Policy } from '@nestjs/authorization';
import { isPlatformAdmin, type PlatformAdmin } from './platform.types.js';

/**
 * Quyền của quản trị toàn hệ thống. Mặc định từ chối: chỉ người đăng nhập bằng phiên
 * `platform_admin_sessions` mới qua, nhân viên khách sạn (kể cả chủ) luôn bị chặn.
 */
@Policy()
export class PlatformPolicy {
  /** Xem và đăng xuất phiên của chính mình (web quản trị). */
  useOwnSession(user: PlatformAdmin | null) {
    return isPlatformAdmin(user);
  }

  /** Đọc nhật ký quản trị hệ thống (`platform_audit_log`), gồm thao tác của người khác. */
  viewPlatformAuditLog(user: PlatformAdmin | null) {
    return isPlatformAdmin(user);
  }

  /**
   * Tạo, đổi tên, đổi thứ tự, xoá (khi chưa gắn khách sạn) khu vực (phương án B, chốt
   * 15/12/2026). Nơi gọi phải ghi nhật ký hệ thống.
   */
  manageAreas(user: PlatformAdmin | null) {
    return isPlatformAdmin(user);
  }

  /**
   * Xem danh sách khách sạn, đặt toạ độ khách sạn (theo mẫu toạ độ tâm khu vực, chưa hỏi chủ
   * dự án). Nơi gọi phải ghi nhật ký hệ thống.
   */
  manageHotelLocations(user: PlatformAdmin | null) {
    return isPlatformAdmin(user);
  }

  /**
   * Thêm, đổi tên, bật/tắt kênh bán; không xoá, không đổi mã. Nơi gọi phải ghi nhật ký hệ thống.
   */
  manageChannels(user: PlatformAdmin | null) {
    return isPlatformAdmin(user);
  }

  /**
   * Xem và thêm điều khoản kênh (hoa hồng, phí, kỳ, hạn huỷ) của từng khách sạn. Chỉ thêm
   * dòng hiệu lực từ ngày mai, không sửa, không xoá. Nơi gọi phải ghi nhật ký hệ thống.
   */
  manageChannelTerms(user: PlatformAdmin | null) {
    return isPlatformAdmin(user);
  }

  /**
   * Khai tên hạng phòng trong email của kênh ứng với hạng phòng nào của khách sạn
   * (docs/thiet-ke-nhan-don-email.md mục 4). Nơi gọi phải ghi nhật ký hệ thống.
   */
  manageChannelRoomMap(user: PlatformAdmin | null) {
    return isPlatformAdmin(user);
  }

  /**
   * Xem và đánh dấu đã xử lý thư của kênh không nhận ra khách sạn nào (docs/thiet-ke-nhan-don-email.md
   * mục 2). Thư của một khách sạn là việc của khách sạn đó. Nơi gọi phải ghi nhật ký hệ thống.
   */
  manageUnmatchedEmails(user: PlatformAdmin | null) {
    return isPlatformAdmin(user);
  }

  /**
   * Nút ẩn danh của quản trị app Khách (chốt 15/12/2026). Nơi gọi phải ghi nhật ký hệ thống.
   */
  manageGuestAppPrivacy(user: PlatformAdmin | null) {
    return isPlatformAdmin(user);
  }

  /**
   * Mở tay máy khách bị chặn giữ chỗ vì không đến (câu 62, TL: A, 21/12/2026). Lượt đếm
   * tính ở mọi khách sạn nên không giao cho nhân viên một khách sạn. Nơi gọi phải ghi
   * nhật ký hệ thống.
   */
  resetGuestNoShows(user: PlatformAdmin | null) {
    return isPlatformAdmin(user);
  }
}
