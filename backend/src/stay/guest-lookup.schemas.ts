import { z } from 'zod';

/**
 * Ô tra khách cũ ở quầy (docs/nghiep-vu-khach-san.md mục 2 bước 1: "gõ CCCD/hộ chiếu,
 * điện thoại hoặc nick"). Một ô, máy chủ tự đoán loại. Chuỗi gõ chỉ đi trong body, không
 * lên URL; lỗi không nhắc lại giá trị đã gửi.
 */
export const guestLookupSchema = z.strictObject({
  query: z
    .string('Gửi query là chuỗi')
    .trim()
    .normalize('NFC')
    .min(2, 'Gõ ít nhất 2 ký tự')
    .max(50, 'Tối đa 50 ký tự')
    .regex(/^[^\p{Cc}\p{Cs}]+$/u, 'Có ký tự không hợp lệ'),
});
export type GuestLookupInput = z.infer<typeof guestLookupSchema>;

/** Số kết quả tối đa trả về một lần: tra đúng người, không liệt kê khách. */
export const GUEST_LOOKUP_LIMIT = 5;

export type GuestLookupKind = 'document' | 'phone' | 'nickname';

/** Giá trị đã chuẩn hoá để so khớp ĐÚNG (không tìm gần đúng, không tìm theo đầu chuỗi). */
export interface GuestLookupTerms {
  /** Số giấy tờ: chữ hoa và số, 6–20 ký tự, có ít nhất một chữ số. */
  document: string | null;
  /** Điện thoại chỉ còn chữ số, đầu `84` hoặc `0084` đổi thành `0`. */
  phone: string | null;
  /** Biệt danh, so qua `guest_key` (bỏ hoa thường, khoảng trắng thừa). */
  nickname: string;
}

const SEPARATORS = /[\s.\-()]/g;

/**
 * Đổi đầu `84`, `0084` về `0` khi theo sau là 9 chữ số, hoặc 10 chữ số bắt đầu bằng 2 (máy
 * bàn, `842838221234` → `02838221234`). Giống hệt cách so ở SQL (`GuestLookupService`).
 */
export function normalizePhone(digits: string): string {
  return digits.replace(/^(?:00)?84(2?\d{9})$/, '0$1');
}

export function lookupTerms(query: string): GuestLookupTerms {
  const compact = query.replace(SEPARATORS, '');
  const upper = compact.toUpperCase();
  const document =
    /^[A-Z0-9]{6,20}$/.test(upper) && /\d/.test(upper) ? upper : null;
  const phone = /^\+?\d{9,15}$/.test(compact)
    ? normalizePhone(compact.replace('+', ''))
    : null;
  return { document, phone, nickname: query };
}

export function lookupKinds(terms: GuestLookupTerms): GuestLookupKind[] {
  const kinds: GuestLookupKind[] = [];
  if (terms.document) kinds.push('document');
  if (terms.phone) kinds.push('phone');
  kinds.push('nickname');
  return kinds;
}
