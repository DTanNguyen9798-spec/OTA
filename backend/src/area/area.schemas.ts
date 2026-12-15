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
      .max(100, 'Tên khu vực tối đa 100 ký tự'),
  );

export const AREA_SORT_ORDER_MAX = 10_000;
const sortOrder = z
  .int('Thứ tự là số nguyên từ 0 đến 10000')
  .min(0, 'Thứ tự là số nguyên từ 0 đến 10000')
  .max(AREA_SORT_ORDER_MAX, 'Thứ tự là số nguyên từ 0 đến 10000');

export const createAreaSchema = z.strictObject({
  name,
  sortOrder: sortOrder.default(0),
});
export type CreateArea = z.infer<typeof createAreaSchema>;

export const updateAreaSchema = z
  .strictObject({ name, sortOrder })
  .partial()
  .refine((v) => Object.keys(v).length > 0, 'Không có gì để sửa');
export type UpdateArea = z.infer<typeof updateAreaSchema>;

export const assignAreaSchema = z.strictObject({
  areaId: z.uuid().toLowerCase(),
});
export type AssignArea = z.infer<typeof assignAreaSchema>;
