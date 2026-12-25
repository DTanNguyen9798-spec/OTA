import { Policy } from '@nestjs/authorization';
import type { StaffPermission, StaffRole, StaffUser } from './staff.types.js';

const has = (user: StaffUser | null, ...roles: StaffRole[]) =>
  user !== null && roles.includes(user.role);

/**
 * Chủ luôn có; người khác chỉ khi Chủ đã cấp (bảng `staff_permissions`). Kiểm mảng vì
 * policy còn có thể nhận người dùng không phải nhân viên (quản trị hệ thống).
 */
const ownerOrGranted = (user: StaffUser | null, permission: StaffPermission) =>
  user !== null &&
  (user.role === 'owner' ||
    (Array.isArray(user.permissions) && user.permissions.includes(permission)));

/** Bảng quyền chủ dự án chốt ngày 14/12/2026. Xem docs/nghiep-vu-khach-san.md, mục 11. */
@Policy()
export class StaffPolicy {
  /** Tạo booking, nhận, trả, chuyển phòng. */
  operateBookings(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /**
   * Khoá tạm phòng và nhập số phòng mở bán cho app Khách, kể cả xem danh sách (chủ dự án
   * chốt: chủ, quản lý, lễ tân; kế toán không). Nơi gọi phải ghi nhật ký.
   */
  manageRoomSales(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /** Sửa booking đã chốt. Nơi gọi phải bắt ghi lý do và ghi nhật ký. */
  editClosedBookings(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /**
   * "Khách đã ở xong": chốt lượt đã xác nhận, giờ ra đã qua mà quầy quên nhận phòng (chủ dự án
   * chốt câu 98: A). Chủ, Quản lý. Đổi số đối soát kênh nên nơi gọi phải đọc lại quyền trong
   * transaction (`lockActor`), bắt ghi lý do và ghi nhật ký.
   */
  completeMissedStays(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /**
   * Bấm "Đã dọn xong" cho phòng khách vừa trả (câu 101: A). Cùng người với nhận, trả phòng
   * (tự chọn, mục 11 chưa có dòng riêng). Chỉ là lời nhắc, không đổi tồn phòng. Nơi gọi đọc
   * lại quyền trong transaction và ghi nhật ký.
   */
  markRoomsCleaned(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /**
   * Duyệt tiền chuyển khoản (lệch tiền, chưa thấy tiền...): Chủ, hoặc người Chủ cấp quyền
   * `approve_payments` (chốt 15/12/2026, "admin = Chủ", mục 11). Dùng ở
   * `PaymentReviewController` (xem và duyệt hàng chờ). Nơi gọi phải đọc lại quyền trong transaction (xem
   * `StaffService.lockActor`) để người vừa bị thu quyền không hoàn tất thao tác đang dở.
   */
  approvePayments(user: StaffUser | null) {
    return ownerOrGranted(user, 'approve_payments');
  }

  /**
   * Duyệt tay booking từ kênh về (mục 2): Chủ, hoặc người Chủ cấp quyền
   * `approve_channel_bookings`. Dùng ở `InboundEmailController` (thư kênh cần xem tay);
   * cùng lưu ý như `approvePayments`.
   */
  approveChannelBookings(user: StaffUser | null) {
    return ownerOrGranted(user, 'approve_channel_bookings');
  }

  /**
   * Đọc thư gốc của kênh (có tên, số điện thoại khách): chỉ Chủ, không cấp riêng được, kể cả
   * người có `approve_channel_bookings` (docs/thiet-ke-nhan-don-email.md mục 4). Nơi gọi phải
   * ghi nhật ký mỗi lần xem.
   */
  viewRawEmails(user: StaffUser | null) {
    return has(user, 'owner');
  }

  /**
   * Ghi giá thật và khoản thu tại quầy (tiền mặt, chuyển khoản, thu thêm, hoàn/sửa bớt).
   * Không có trong bảng chốt: tự chọn theo quyền vận hành booking (Chủ, Quản lý, Lễ tân);
   * Kế toán chỉ xem. Chưa hỏi chủ dự án. Nơi gọi phải ghi nhật ký.
   */
  recordPayments(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /**
   * Sửa giá của booking đã huỷ hoặc đã có khoản thu: chỉ Chủ, Quản lý (review PR #108, chưa
   * hỏi chủ dự án). Booking chưa thu đồng nào thì theo `recordPayments`. Nơi gọi phải kiểm
   * dưới khoá booking.
   */
  editLockedPrice(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /**
   * Đánh dấu hoặc bỏ đánh dấu đơn không hoàn tiền (mục 12, "Huỷ"): đổi cách đối soát
   * đơn huỷ, không đến. Chủ dự án chốt (câu 52): Chủ, Quản lý, Lễ tân. Nơi gọi phải ghi
   * nhật ký.
   */
  markNonRefundable(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /**
   * Xem và chọn kênh nào được đánh dấu không hoàn tiền: chỉ Chủ (chủ dự án chốt, câu 52).
   * Nơi gọi phải ghi nhật ký.
   */
  manageNonRefundableChannels(user: StaffUser | null) {
    return has(user, 'owner');
  }

  /**
   * Kết ca tiền mặt (câu 102: A): xem két đang mở, ghi và huỷ khoản chi lấy từ két, kết ca.
   * Tự chọn theo người ghi tiền tại quầy (`recordPayments`: Chủ, Quản lý, Lễ tân); Kế toán
   * không cầm két. Nơi gọi đọc lại quyền trong transaction (`lockActor`) và ghi nhật ký.
   */
  closeCashShifts(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /** Xem lại các phiếu kết ca đã chốt: Chủ, Quản lý (câu 102: A). Chỉ đọc. */
  viewCashShifts(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /** Xem giá thật và các khoản đã thu của booking. Không có trong bảng chốt: thêm Kế toán. */
  viewPayments(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist', 'accountant');
  }

  /**
   * Xem báo cáo đối soát kênh (mục 3), chỉ đọc. Không có trong bảng chốt mục 11: tự chọn
   * Chủ, Quản lý, Kế toán (việc của kế toán; lễ tân không cần công nợ kênh). Chủ dự án chốt
   * 22/12/2026 (câu 57).
   */
  viewSettlements(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'accountant');
  }

  /**
   * Khoá kỳ đối soát của kênh: Chủ, Kế toán (câu 68 hàng chờ, làm theo khuyến nghị, chủ dự án
   * chưa trả lời). Nơi gọi phải ghi nhật ký.
   */
  lockSettlements(user: StaffUser | null) {
    return has(user, 'owner', 'accountant');
  }

  /**
   * Mở khoá kỳ đối soát: chỉ Chủ, để người khoá không tự mở ra sửa (tự chọn khi làm câu 68).
   * Nơi gọi phải bắt ghi lý do và ghi nhật ký.
   */
  unlockSettlements(user: StaffUser | null) {
    return has(user, 'owner');
  }

  /** Cấp, thu quyền duyệt cho từng nhân viên: chỉ Chủ. Nơi gọi phải ghi nhật ký. */
  grantApprovals(user: StaffUser | null) {
    return has(user, 'owner');
  }

  /** Giấy tờ khách ĐANG Ở, để khai lưu trú. Nơi gọi phải ghi nhật ký mỗi lần xem. */
  viewCurrentGuestDocuments(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /**
   * Xem ai còn thiếu khai lưu trú và đánh dấu đã khai (mục 5). Không có trong bảng chốt
   * mục 11: chọn chặt, đúng những người xem được giấy tờ khách đang ở (khai phải đối chiếu
   * giấy tờ); Kế toán không. Khách cũ nơi gọi kiểm thêm `viewPastGuestDocuments`. Chủ
   * dự án chốt 22/12/2026 (câu 57). Nơi gọi phải ghi nhật ký mỗi lần đánh dấu.
   */
  declareStayGuests(user: StaffUser | null) {
    return this.viewCurrentGuestDocuments(user);
  }

  /**
   * Xoá cứng hồ sơ lưu trú nhập nhầm (mục 5): chỉ Chủ (chủ dự án TL "A", mục 39 hàng chờ).
   * Không cấp riêng được. Nơi gọi phải ghi nhật ký trong cùng transaction với lệnh xoá.
   */
  deleteStayGuests(user: StaffUser | null) {
    return has(user, 'owner');
  }

  /** Giấy tờ khách cũ. Nơi gọi phải ghi nhật ký mỗi lần xem. */
  viewPastGuestDocuments(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /**
   * Tra khách cũ theo giấy tờ, điện thoại, biệt danh (mục 2 bước 1). Bảng chốt mục 11 chỉ
   * có "xem giấy tờ khách cũ": tra theo giấy tờ khách cũ là dùng dữ liệu đó, nên chọn
   * phương án chặt nhất là chủ và quản lý, lễ tân chưa được (chủ dự án chốt 22/12/2026, câu 57, 60). Nơi gọi
   * phải ghi nhật ký mỗi lần tra.
   */
  lookupPastGuests(user: StaffUser | null) {
    return this.viewPastGuestDocuments(user);
  }

  /** Số nhận tin nhắn dự phòng khi đơn chưa ai nhận (Q5, theo đề xuất). */
  manageAlertContacts(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /**
   * Xem bật báo lại và hạn mức tin mỗi ngày. Không có trong bảng chốt: ai nhận đơn cũng xem
   * được, để quầy biết tin nhắn dự phòng đang tắt vì hết hạn mức.
   */
  viewAlertSettings(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /** Bật/tắt báo lại và sửa hạn mức tin (tốn tiền), theo quyền số nhận tin. Nơi gọi phải ghi nhật ký. */
  manageAlertSettings(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /**
   * Xem tỷ lệ đơn nhận trong 60 giây, số tin nhắn mỗi ngày và đơn nhận trễ theo lễ tân:
   * chỉ chủ và quản lý (chủ dự án chốt 22/12/2026, câu 53). Chỉ đọc, không ghi nhật ký.
   */
  viewAckStats(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  viewAuditLog(user: StaffUser | null) {
    return has(user, 'owner');
  }

  /** Xem quy tắc nhận khách đặt trên app, để trả lời khách. */
  viewBookingRules(user: StaffUser | null) {
    return user !== null;
  }

  /** Sửa quy tắc nhận khách đặt trên app. Nơi gọi phải ghi nhật ký. */
  manageBookingRules(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /** Xem phút dọn phòng giữa hai khách. */
  viewCleaning(user: StaffUser | null) {
    return user !== null;
  }

  /** Sửa phút dọn phòng. Không có trong bảng chốt, theo mẫu quy tắc nhận khách. Nơi gọi phải ghi nhật ký. */
  manageCleaning(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /** Xem ngưỡng đóng kênh (chủ dự án chốt 24/12/2026: mọi nhân viên). */
  viewChannelThresholds(user: StaffUser | null) {
    return user !== null;
  }

  /** Sửa ngưỡng đóng kênh: Chủ, Quản lý (chốt 24/12/2026). Nơi gọi phải ghi nhật ký. */
  manageChannelThresholds(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /** Xem bảng giá thường theo hạng phòng, để báo giá cho khách. */
  viewRoomRates(user: StaffUser | null) {
    return user !== null;
  }

  /**
   * Sửa bảng giá theo hạng phòng. Không có trong bảng chốt, theo mẫu quy tắc nhận khách và
   * phút dọn phòng (chủ và quản lý). Nơi gọi phải ghi nhật ký.
   */
  manageRoomRates(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /**
   * Thêm hạng phòng và phòng (đổi tồn phòng của mọi kênh). Không có trong bảng chốt, theo
   * mẫu bảng giá (chủ và quản lý). Nơi gọi phải ghi nhật ký.
   */
  manageRooms(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /**
   * Xem danh sách khu vực, gán hoặc gỡ khu vực cho khách sạn mình (phương án B, chốt
   * 15/12/2026). Tạo, đổi tên khu vực là việc của quản trị hệ thống (`PlatformPolicy`).
   * Nơi gọi phải ghi nhật ký.
   */
  assignHotelArea(user: StaffUser | null) {
    return has(user, 'owner');
  }

  /** Xem nút ẩn danh thông tin khách của khách sạn mình (và nút của app Khách). */
  viewGuestPrivacy(user: StaffUser | null) {
    return user !== null;
  }

  /**
   * Bật/tắt ẩn danh thông tin khách của khách sạn mình (chốt 15/12/2026). Không có trong
   * bảng chốt, theo mẫu quy tắc nhận khách (chủ và quản lý). Nơi gọi phải ghi nhật ký.
   */
  manageGuestPrivacy(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /** Vào được phần quản lý tài khoản. Từng tài khoản còn phải qua `manageRole`. */
  manageStaff(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
  }

  /** Chủ quản lý mọi vai trò, quản lý chỉ quản lý lễ tân. */
  manageRole(user: StaffUser, role: StaffRole) {
    return (
      user.role === 'owner' ||
      (user.role === 'manager' && role === 'receptionist')
    );
  }
}
