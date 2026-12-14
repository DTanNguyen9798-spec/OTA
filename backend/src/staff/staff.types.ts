export const STAFF_ROLES = [
  'owner',
  'manager',
  'receptionist',
  'accountant',
] as const;
export type StaffRole = (typeof STAFF_ROLES)[number];

/** Nhân viên đang đăng nhập, đọc lại từ database ở mỗi request. */
export interface StaffUser {
  id: string;
  /** Mọi truy vấn dữ liệu khách sạn phải lọc theo giá trị này, không lấy từ client. */
  hotelId: string;
  code: string;
  displayName: string;
  role: StaffRole;
  mustChangePassword: boolean;
  sessionId: string;
}

declare module '@nestjs/authentication' {
  interface AuthenticationTypes {
    user: StaffUser;
  }
}
