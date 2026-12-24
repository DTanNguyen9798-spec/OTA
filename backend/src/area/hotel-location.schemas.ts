import { z } from 'zod';
import { codeSchema } from '../staff/staff.schemas.js';

/** Mã khách sạn trên đường dẫn (như lúc đăng nhập). */
export const hotelCodeParamSchema = codeSchema;

const degrees = (label: string, max: number) => {
  const text = `${label} là số từ -${max} đến ${max}`;
  return z.number(text).min(-max, text).max(max, text).nullable().optional();
};

export const HOTEL_ADDRESS_MAX = 300;

const addressText = `Địa chỉ là chữ trên một dòng, tối đa ${HOTEL_ADDRESS_MAX} ký tự`;
/** Không gửi: giữ nguyên. Chuỗi rỗng hoặc `null`: xoá. */
const address = z
  .string(addressText)
  .normalize('NFC')
  .trim()
  .max(HOTEL_ADDRESS_MAX, addressText)
  .regex(/^[^\p{Cc}\u2028\u2029]*$/u, addressText)
  .transform((value) => value || null)
  .nullable()
  .optional();

/**
 * Toạ độ khách sạn (WGS84), luôn đi theo cặp. Cả hai `null` là xoá, cả hai vắng mặt là giữ
 * nguyên. Kèm địa chỉ nếu sửa.
 */
export const hotelLocationSchema = z
  .strictObject({
    lat: degrees('Vĩ độ', 90),
    lng: degrees('Kinh độ', 180),
    address,
  })
  .refine(
    (v) =>
      (v.lat === null) === (v.lng === null) &&
      (v.lat === undefined) === (v.lng === undefined),
    'Vĩ độ và kinh độ phải đi cùng nhau',
  );
export type HotelLocation = z.infer<typeof hotelLocationSchema>;
