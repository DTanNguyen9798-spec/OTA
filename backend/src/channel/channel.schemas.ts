import { z } from 'zod';

export const CHANNEL_CODE_MAX = 32;
export const CHANNEL_NAME_MAX = 100;

const CODE_MESSAGE =
  'Mã kênh gồm 2 đến 32 ký tự a-z, 0-9, dấu gạch dưới, bắt đầu bằng chữ';

// Mã kênh mới. Không nhận chữ hoa hay dấu cách rồi tự sửa: mã ghi vào booking mãi mãi,
// người tạo phải thấy đúng mã sẽ lưu.
const newCode = z
  .string(CODE_MESSAGE)
  .regex(/^[a-z][a-z0-9_]{1,31}$/, CODE_MESSAGE);

/** Mã trên đường dẫn: khớp CHECK của bảng (kênh cũ có thể ngắn hơn quy tắc mới). */
export const channelCodeParamSchema = z
  .string()
  .max(CHANNEL_CODE_MAX)
  .regex(/^[a-z][a-z0-9_]*$/, 'Mã kênh không hợp lệ');

// NFC và gọn khoảng trắng như tên khu vực: tránh hai kênh trông giống hệt nhau.
const name = z
  .string('Tên kênh không được trống')
  .normalize('NFC')
  .transform((v) => v.trim().replace(/\s+/g, ' '))
  .pipe(
    z
      .string()
      .min(1, 'Tên kênh không được trống')
      .max(CHANNEL_NAME_MAX, 'Tên kênh tối đa 100 ký tự')
      .regex(/^[^\p{Cc}\p{Cs}]+$/u, 'Tên kênh chứa ký tự không hợp lệ'),
  );

export const createChannelSchema = z.strictObject({
  code: newCode,
  name,
  /** Kênh có cấp mã đơn (như G2J, EZ). Chỉ đặt lúc tạo. */
  hasExternalCode: z.boolean().default(false),
  /**
   * Kênh nhắn tin (như Zalo, Facebook): khách trả thẳng khách sạn, đối soát theo luật
   * riêng của view `booking_settlement`. Chỉ đặt lúc tạo: đổi sau làm lệch số kỳ cũ.
   */
  isMessaging: z.boolean().default(false),
});
export type CreateChannel = z.infer<typeof createChannelSchema>;

// Không có `code`, `hasExternalCode`, `isMessaging`: không đổi được sau khi tạo (strictObject báo 400).
export const updateChannelSchema = z
  .strictObject({ name, isActive: z.boolean() })
  .partial()
  .refine((v) => Object.keys(v).length > 0, 'Không có gì để sửa');
export type UpdateChannel = z.infer<typeof updateChannelSchema>;
