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

const roomCodeSchema = z
  .string()
  .trim()
  .toUpperCase()
  .max(16, 'Mã phòng tối đa 16 ký tự')
  .regex(
    /^[A-Z0-9]+(-[A-Z0-9]+)*$/,
    'Mã phòng gồm chữ cái không dấu, số, có thể có dấu gạch ngang ở giữa',
  );

export const createRoomSchema = z.strictObject({
  roomTypeId: idSchema,
  code: roomCodeSchema,
});
export type CreateRoom = z.infer<typeof createRoomSchema>;

// Ngừng hoặc bật lại, sửa mã, đổi hạng; gửi một hoặc nhiều trường. Đổi hạng chỉ được khi
// phòng chưa từng có lượt ở nào (xem RoomSetupService.updateRoom).
export const updateRoomSchema = z
  .strictObject({
    isActive: z.boolean().optional(),
    code: roomCodeSchema.optional(),
    roomTypeId: idSchema.optional(),
  })
  .refine((v) => Object.keys(v).length > 0, 'Không có gì để sửa');
export type UpdateRoom = z.infer<typeof updateRoomSchema>;
