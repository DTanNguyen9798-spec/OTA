import { z } from 'zod';
import { displayNameSchema, idSchema } from '../staff/staff.schemas.js';

/** Hạng phòng vừa thêm. */
export interface RoomTypeCreated {
  id: string;
  code: string;
  name: string;
  sortOrder: number;
}

/** Phòng vừa thêm. */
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
