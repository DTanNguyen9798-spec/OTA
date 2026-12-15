import { z } from 'zod';
import type { DatabaseService } from '../database/database.service.js';

/**
 * Ẩn danh thông tin khách với khách sạn: hai nút độc lập (docs/nghiep-vu-khach-san.md,
 * mục 5, chốt 15/12/2026, phương án A).
 * - `hotelAnonymous`: nút của khách sạn (`hotels.guest_anonymous`).
 * - `guestAppAnonymous`: nút của quản trị app Khách (`platform_settings.guest_app_anonymous`).
 */
export interface GuestPrivacyFlags {
  hotelAnonymous: boolean;
  guestAppAnonymous: boolean;
}

/** Kênh của đơn khách tự đặt trên app Khách (kể cả nhân viên chọn nhầm kênh này: ẩn cho chắc). */
export const GUEST_APP_CHANNEL = 'direct';

/**
 * Khách sạn có được thấy đầy đủ thông tin khách của đơn này không.
 * Đơn từ app Khách: chỉ khi CẢ HAI nút đều tắt. Đơn khác: theo nút của khách sạn.
 * Khi ẩn, khách sạn chỉ thấy mã đơn, mã check-in và biệt danh.
 */
export function guestDetailsVisible(
  flags: GuestPrivacyFlags,
  channelCode: string,
): boolean {
  if (flags.hotelAnonymous) return false;
  return channelCode !== GUEST_APP_CHANNEL || !flags.guestAppAnonymous;
}

/** Thiếu dòng cài đặt (không nên xảy ra) thì coi như đang ẩn danh. */
const SAFE_DEFAULT: GuestPrivacyFlags = {
  hotelAnonymous: true,
  guestAppAnonymous: true,
};

/** Đọc hai nút cho một khách sạn. */
export async function readGuestPrivacy(
  db: Pick<DatabaseService, 'query'>,
  hotelId: string,
): Promise<GuestPrivacyFlags> {
  const rows = await db.query<Partial<GuestPrivacyFlags>>(
    `SELECT h.guest_anonymous AS "hotelAnonymous",
       s.guest_app_anonymous AS "guestAppAnonymous"
     FROM hotels h LEFT JOIN platform_settings s ON s.id
     WHERE h.id = $1`,
    [hotelId],
  );
  const row = rows[0];
  return {
    hotelAnonymous: row?.hotelAnonymous ?? SAFE_DEFAULT.hotelAnonymous,
    guestAppAnonymous: row?.guestAppAnonymous ?? SAFE_DEFAULT.guestAppAnonymous,
  };
}

/** Bật (`true`) hoặc tắt (`false`) ẩn danh. Dùng cho cả hai nút. */
export const updateGuestPrivacySchema = z.strictObject({
  anonymous: z.boolean('Gửi anonymous là true hoặc false'),
});
export type UpdateGuestPrivacy = z.infer<typeof updateGuestPrivacySchema>;
