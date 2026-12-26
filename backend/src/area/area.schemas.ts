import { z } from 'zod';

// NFC: cùng một chữ có dấu nhưng bàn phím Windows và điện thoại có thể gửi chuỗi byte khác
// nhau; không chuẩn hoá thì "Quận 1" gõ ở hai máy thành hai khu vực khác nhau.
const name = z
  .string()
  .normalize('NFC')
  .transform((v) => v.trim().replace(/\s+/g, ' '))
  .pipe(
    z
      .string()
      .min(1, 'Tên khu vực không được trống')
      .max(100, 'Tên khu vực tối đa 100 ký tự')
      .regex(/^[^\p{Cc}\p{Cs}]*$/u, 'Tên khu vực chứa ký tự không hợp lệ'),
  );

export const AREA_SORT_ORDER_MAX = 10_000;
const sortOrder = z
  .int('Thứ tự là số nguyên từ 0 đến 10000')
  .min(0, 'Thứ tự là số nguyên từ 0 đến 10000')
  .max(AREA_SORT_ORDER_MAX, 'Thứ tự là số nguyên từ 0 đến 10000');

// Toạ độ tâm khu vực (WGS84). null cả hai = chưa có / xoá toạ độ.
const centerLat = z
  .number('Vĩ độ là số từ -90 đến 90')
  .min(-90, 'Vĩ độ là số từ -90 đến 90')
  .max(90, 'Vĩ độ là số từ -90 đến 90')
  .nullable();
const centerLng = z
  .number('Kinh độ là số từ -180 đến 180')
  .min(-180, 'Kinh độ là số từ -180 đến 180')
  .max(180, 'Kinh độ là số từ -180 đến 180')
  .nullable();

// Ràng buộc areas_center_both: hai toạ độ cùng có hoặc cùng trống. Gửi thì phải gửi đủ cặp.
const centerPaired = (v: {
  centerLat?: number | null;
  centerLng?: number | null;
}) =>
  (v.centerLat === undefined) === (v.centerLng === undefined) &&
  (v.centerLat === null) === (v.centerLng === null);
const CENTER_PAIR_MESSAGE = 'Vĩ độ và kinh độ phải đi cùng nhau';

export const createAreaSchema = z
  .strictObject({
    name,
    sortOrder: sortOrder.default(0),
    centerLat: centerLat.optional(),
    centerLng: centerLng.optional(),
  })
  .refine(centerPaired, CENTER_PAIR_MESSAGE);
export type CreateArea = z.infer<typeof createAreaSchema>;

export const updateAreaSchema = z
  .strictObject({ name, sortOrder, centerLat, centerLng })
  .partial()
  .refine((v) => Object.keys(v).length > 0, 'Không có gì để sửa')
  .refine(centerPaired, CENTER_PAIR_MESSAGE);
export type UpdateArea = z.infer<typeof updateAreaSchema>;

export const assignAreaSchema = z.strictObject({
  areaId: z.uuid().toLowerCase(),
});
export type AssignArea = z.infer<typeof assignAreaSchema>;
