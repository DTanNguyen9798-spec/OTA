import { z } from 'zod';
import { channelCodeParamSchema } from './channel.schemas.js';

export const EXTERNAL_ROOM_NAME_MAX = 200;

/**
 * Chuẩn hoá tên hạng phòng của kênh: NFC, gọn khoảng trắng. Lúc khai và lúc đọc email phải
 * dùng chung hàm này, nếu không tên trông giống nhau vẫn không khớp. Hoa thường do
 * database bỏ qua (`lower(external_name)`).
 */
export const normalizeExternalRoomName = (name: string) =>
  name.normalize('NFC').trim().replace(/\s+/g, ' ');

const externalName = z
  .string('Tên hạng phòng của kênh không được trống')
  .transform(normalizeExternalRoomName)
  .pipe(
    z
      .string()
      .min(1, 'Tên hạng phòng của kênh không được trống')
      .max(
        EXTERNAL_ROOM_NAME_MAX,
        `Tên hạng phòng của kênh tối đa ${EXTERNAL_ROOM_NAME_MAX} ký tự`,
      )
      .regex(
        /^[^\p{Cc}\p{Cs}]+$/u,
        'Tên hạng phòng của kênh chứa ký tự không hợp lệ',
      ),
  );

// Khớp CHECK của `room_types.code`.
const roomTypeCode = z
  .string('Thiếu mã hạng phòng')
  .max(100, 'Mã hạng phòng không hợp lệ')
  .regex(/^[A-Z][A-Z0-9_]*$/, 'Mã hạng phòng không hợp lệ');

export const createChannelRoomMapSchema = z.strictObject({
  channelCode: channelCodeParamSchema,
  /** Tên hạng phòng đúng như trong email của kênh. */
  externalName,
  roomTypeCode,
});
export type CreateChannelRoomMap = z.infer<typeof createChannelRoomMapSchema>;

/** Chỉ đổi hạng phòng. Sai tên hoặc sai kênh thì xoá dòng đó và khai lại. */
export const updateChannelRoomMapSchema = z.strictObject({ roomTypeCode });
export type UpdateChannelRoomMap = z.infer<typeof updateChannelRoomMapSchema>;
