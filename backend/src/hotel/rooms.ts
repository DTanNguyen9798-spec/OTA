import { z } from 'zod';

export interface RoomType {
  roomTypeId: string;
  code: string;
  name: string;
}

export interface Room {
  roomId: string;
  roomTypeId: string;
  /** Số phòng, vd. "102". */
  code: string;
}

/**
 * Mã hạng theo CHECK của `room_types.code`. Độ dài tối đa của mã, tên và số phòng là trần
 * kỹ thuật, chủ dự án chưa chốt.
 */
export const createRoomTypeSchema = z.strictObject({
  code: z
    .string()
    .trim()
    .toUpperCase()
    .regex(
      /^[A-Z][A-Z0-9_]{0,31}$/,
      'Mã hạng gồm tối đa 32 chữ cái không dấu, số hoặc dấu gạch dưới, bắt đầu bằng chữ',
    ),
  // NFC: cùng một chữ có dấu có thể tới bằng chuỗi byte khác nhau, làm lọt kiểm tra trùng.
  name: z
    .string()
    .normalize('NFC')
    .trim()
    .min(1, 'Nhập tên hạng phòng')
    .max(100, 'Tên hạng phòng tối đa 100 ký tự')
    .regex(/^\P{Cc}+$/u, 'Tên chứa ký tự không hợp lệ'),
});
export type CreateRoomType = z.infer<typeof createRoomTypeSchema>;

/** Không nhận số 0 đứng đầu, để "102" và "0102" không thành hai phòng. */
export const createRoomSchema = z.strictObject({
  code: z
    .string()
    .trim()
    .regex(/^[1-9][0-9]{0,5}$/, 'Số phòng là số nguyên dương, tối đa 6 chữ số'),
});
export type CreateRoom = z.infer<typeof createRoomSchema>;
