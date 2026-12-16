import { Policy } from '@nestjs/authorization';
import type { StaffRole, StaffUser } from './staff.types.js';

const has = (user: StaffUser | null, ...roles: StaffRole[]) =>
  user !== null && roles.includes(user.role);

/** Bảng quyền chủ dự án chốt ngày 14/12/2026. Xem docs/nghiep-vu-khach-san.md, mục 11. */
@Policy()
export class StaffPolicy {
  /** Tạo booking, nhận, trả, chuyển phòng. */
  operateBookings(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /** Sửa booking đã chốt. Nơi gọi phải bắt ghi lý do và ghi nhật ký. */
  editClosedBookings(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /**
   * Duyệt tiền chuyển khoản: chỉ Chủ (chốt 15/12/2026, "admin = Chủ", mục 11). Chủ cấp
   * quyền cho người khác qua màn phân quyền là việc sau, chưa làm.
   */
  approvePayments(user: StaffUser | null) {
    return has(user, 'owner');
  }

  /** Giấy tờ khách ĐANG Ở, để khai lưu trú. Nơi gọi phải ghi nhật ký mỗi lần xem. */
  viewCurrentGuestDocuments(user: StaffUser | null) {
    return has(user, 'owner', 'manager', 'receptionist');
  }

  /** Giấy tờ khách cũ. Nơi gọi phải ghi nhật ký mỗi lần xem. */
  viewPastGuestDocuments(user: StaffUser | null) {
    return has(user, 'owner', 'manager');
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
