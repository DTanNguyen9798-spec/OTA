import { z } from 'zod';
import { codeSchema } from '../staff/staff.schemas.js';

/** Mã khách sạn trên đường dẫn (như lúc đăng nhập). */
export const hotelCodeParamSchema = codeSchema;

const degrees = (label: string, max: number) => {
  const text = `${label} là số từ -${max} đến ${max}`;
  return z.number(text).min(-max, text).max(max, text).nullable();
};

/** Toạ độ khách sạn (WGS84), luôn gửi đủ cặp. Cả hai `null` là xoá. */
export const hotelLocationSchema = z
  .strictObject({ lat: degrees('Vĩ độ', 90), lng: degrees('Kinh độ', 180) })
  .refine(
    (v) => (v.lat === null) === (v.lng === null),
    'Vĩ độ và kinh độ phải đi cùng nhau',
  );
export type HotelLocation = z.infer<typeof hotelLocationSchema>;
