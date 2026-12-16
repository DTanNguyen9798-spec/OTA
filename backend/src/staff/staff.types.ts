export const STAFF_ROLES = [
  'owner',
  'manager',
  'receptionist',
  'accountant',
] as const;
export type StaffRole = (typeof STAFF_ROLES)[number];

/**
 * Quyền duyệt Chủ cấp riêng cho từng người (bảng `staff_permissions`). Chủ luôn có mọi
 * quyền này nên không cần cấp. Mặc định không ai ngoài Chủ có.
 */
export const STAFF_PERMISSIONS = [
  'approve_payments',
  'approve_channel_bookings',
] as const;
export type StaffPermission = (typeof STAFF_PERMISSIONS)[number];

/** Nhân viên đang đăng nhập, đọc lại từ database ở mỗi request. */
export interface StaffUser {
  id: string;
  /** Mọi truy vấn dữ liệu khách sạn phải lọc theo giá trị này, không lấy từ client. */
  hotelId: string;
  code: string;
  displayName: string;
  role: StaffRole;
  /** Quyền được Chủ cấp riêng, đọc lại ở mỗi request nên thu quyền có hiệu lực ngay. */
  permissions: StaffPermission[];
  mustChangePassword: boolean;
  sessionId: string;
}

declare module '@nestjs/authentication' {
  interface AuthenticationTypes {
    user: StaffUser;
  }
}
