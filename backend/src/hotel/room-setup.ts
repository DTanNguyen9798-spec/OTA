import { z } from 'zod';
import { displayNameSchema, idSchema } from '../staff/staff.schemas.js';

/** Hạng phòng vừa thêm hoặc vừa sửa. */
export interface RoomTypeCreated {
  id: string;
  code: string;
  name: string;
  sortOrder: number;
  /** Rỗng: chưa nhập. */
  description: string;
  amenities: string[];
}

// Giống CHECK của migration `mo-ta-hang-phong`. Đếm theo ký tự Unicode như `char_length`.
export const DESCRIPTION_MAX = 500;
export const AMENITIES_MAX = 20;
export const AMENITY_MAX = 40;

const atMost = (max: number) => (value: string) =>
  (value.match(/./gsu)?.length ?? 0) <= max;

// Cho xuống dòng, không nhận ký tự điều khiển khác. Rỗng là xoá mô tả.
const descriptionSchema = z
  .string()
  .transform((v) => v.replace(/\r\n?/g, '\n').normalize('NFC').trim())
  .refine(
    (v) => /^([^\p{Cc}\p{Cs}]|\n)*$/u.test(v),
    'Mô tả chứa ký tự không hợp lệ',
  )
  .refine(atMost(DESCRIPTION_MAX), `Mô tả tối đa ${DESCRIPTION_MAX} ký tự`);

const amenitySchema = z
  .string()
  .transform((v) => v.normalize('NFC').trim())
  .refine(
    (v) => /^[^\p{Cc}\p{Cs}]+$/u.test(v),
    'Tiện ích trống hoặc có ký tự không hợp lệ',
  )
  .refine(
    (v) => /[\p{L}\p{N}]/u.test(v),
    'Tiện ích cần có ít nhất một chữ hoặc số',
  )
  .refine(atMost(AMENITY_MAX), `Mỗi tiện ích tối đa ${AMENITY_MAX} ký tự`);

// Thay cả danh sách; mục trùng (không kể hoa thường) giữ mục đầu.
const amenitiesSchema = z
  .array(amenitySchema)
  .max(AMENITIES_MAX, `Tối đa ${AMENITIES_MAX} tiện ích`)
  .transform((items) => {
    const keys = items.map((v) => v.toLowerCase());
    return items.filter((_, i) => keys.indexOf(keys[i]) === i);
  });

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

// Nội dung người sửa đang thấy, chỉ để so: không chuẩn hoá, không áp luật nhập (bản đã lưu
// có thể trước luật mới). Giới hạn chỉ để chặn gửi quá lớn.
const expectedInfoSchema = z.strictObject({
  description: z.string().max(2000),
  amenities: z.array(z.string().max(200)).max(AMENITIES_MAX),
});

// Sửa tên, mô tả, tiện ích; trường vắng mặt là giữ nguyên (app cũ chỉ gửi tên). Mã hạng không
// đổi sau khi tạo: màn map hạng theo kênh tìm hạng bằng mã. `expected` khác bản đang lưu thì
// 409 `room_type_info_changed`; app cũ không gửi thì không so.
export const updateRoomTypeSchema = z
  .strictObject({
    name: displayNameSchema.optional(),
    description: descriptionSchema.optional(),
    amenities: amenitiesSchema.optional(),
    expected: expectedInfoSchema.optional(),
  })
  .refine(
    (v) => Object.keys(v).some((k) => k !== 'expected'),
    'Không có gì để sửa',
  );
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
