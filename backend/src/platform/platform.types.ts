/**
 * Quản trị toàn hệ thống (chủ dự án, nhân viên nền tảng) đang đăng nhập, đọc lại từ
 * database ở mỗi request. Không thuộc khách sạn nào, không có vai trò khách sạn.
 */
export interface PlatformAdmin {
  /** Phân biệt với `StaffUser`: policy chỉ tin trường này. */
  kind: 'platform_admin';
  id: string;
  code: string;
  displayName: string;
  sessionId: string;
}

export const isPlatformAdmin = (user: unknown): user is PlatformAdmin =>
  typeof user === 'object' &&
  user !== null &&
  (user as { kind?: unknown }).kind === 'platform_admin';
