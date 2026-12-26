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
  .regex(/^[^\p{Cc}\p{Cs}\u2028\u2029]*$/u, addressText)
  .transform((value) => value || null)
  .nullable()
  .optional();

const phoneText =
  'Số điện thoại là số di động (10 số), máy bàn có mã vùng (11 số) hoặc 1800/1900 (8 hoặc 10 số)';
/**
 * Số điện thoại công khai của khách sạn. Lưu dạng chỉ có chữ số: bỏ dấu ngăn, đổi đầu `+84`,
 * `0084`, `84` về `0`. Không gửi: giữ nguyên. Chuỗi rỗng hoặc `null`: xoá.
 * Khớp ràng buộc `hotels_phone_format`.
 */
const phone = z
  .string(phoneText)
  .max(40, phoneText)
  .trim()
  // Chỉ có dấu ngăn thì là gõ nhầm, không coi là xoá số.
  .regex(/^$|[0-9]/, phoneText)
  .transform((value) =>
    value
      .replace(/[\s.\-\u2010-\u2015()/]/g, '')
      .replace(/^(?:\+|00)?840?(?=(?:2\d{9}|[35789]\d{8})$)/, '0'),
  )
  .refine(
    (value) =>
      /^(?:0[35789]\d{8}|02\d{9}|1[89]00\d{4}(?:\d{2})?)?$/.test(value),
    phoneText,
  )
  .transform((value) => value || null)
  .nullable()
  .optional();

/**
 * Toạ độ khách sạn (WGS84), luôn đi theo cặp. Cả hai `null` là xoá, cả hai vắng mặt là giữ
 * nguyên. Kèm địa chỉ, số điện thoại nếu sửa.
 */
export const hotelLocationSchema = z
  .strictObject({
    lat: degrees('Vĩ độ', 90),
    lng: degrees('Kinh độ', 180),
    address,
    phone,
  })
  .refine(
    (v) =>
      (v.lat === null) === (v.lng === null) &&
      (v.lat === undefined) === (v.lng === undefined),
    'Vĩ độ và kinh độ phải đi cùng nhau',
  );
export type HotelLocation = z.infer<typeof hotelLocationSchema>;
