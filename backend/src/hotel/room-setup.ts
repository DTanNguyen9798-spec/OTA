import { z } from 'zod';
import { displayNameSchema, idSchema } from '../staff/staff.schemas.js';

/** Hạng phòng vừa thêm hoặc vừa sửa. */
export interface RoomTypeCreated {
  id: string;
  code: string;
  name: string;
  sortOrder: number;
}

/** Phòng vừa thêm hoặc vừa sửa. */
export interface RoomCreated {
  id: string;
  roomTypeId: string;
  code: string;
  isActive: boolean;
}

// Dạng mã theo CHECK của `room_types` và `rooms`. Độ dài tối đa là trần kỹ thuật để chặn gõ
// nhầm, chủ dự án chưa chốt.
export const createRoomTypeSchema = z.strictObject({
  code: z
    .string()
    .trim()
    .toUpperCase()
    .regex(
      /^[A-Z][A-Z0-9_]{0,31}$/,
      'Mã hạng gồm 1-32 chữ cái không dấu, số hoặc dấu gạch dưới, bắt đầu bằng chữ',
    ),
  name: displayNameSchema,
});
export type CreateRoomType = z.infer<typeof createRoomTypeSchema>;

// Chỉ sửa tên. Mã hạng không đổi sau khi tạo: màn map hạng theo kênh tìm hạng bằng mã.
export const updateRoomTypeSchema = z.strictObject({
  name: displayNameSchema,
});
export type UpdateRoomType = z.infer<typeof updateRoomTypeSchema>;

export const createRoomSchema = z.strictObject({
  roomTypeId: idSchema,
  code: z
    .string()
    .trim()
    .toUpperCase()
    .max(16, 'Mã phòng tối đa 16 ký tự')
    .regex(
      /^[A-Z0-9]+(-[A-Z0-9]+)*$/,
      'Mã phòng gồm chữ cái không dấu, số, có thể có dấu gạch ngang ở giữa',
    ),
});
export type CreateRoom = z.infer<typeof createRoomSchema>;

// Chỉ ngừng hoặc bật lại. Sửa mã và đổi hạng của phòng chưa làm.
export const updateRoomSchema = z.strictObject({
  isActive: z.boolean(),
});
export type UpdateRoom = z.infer<typeof updateRoomSchema>;
