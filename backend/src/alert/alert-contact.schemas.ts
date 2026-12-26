import { z } from 'zod';

/** Dấu ngăn người ta hay gõ: khoảng trắng, chấm, gạch, ngoặc. */
const SEPARATORS = /[\s.\-()]/g;
/** Di động Việt Nam: đầu 3, 5, 7, 8, 9 và 8 số sau. Số bàn không nhận được SMS hay Zalo. */
const MOBILE = /^(?:0|\+?84)([35789][0-9]{8})$/;

/** Chuẩn hoá về +84xxxxxxxxx. Thông báo lỗi không nhắc lại số đã gửi. */
export const vietnamMobileSchema = z
  .string()
  .max(32, 'Số di động Việt Nam không hợp lệ')
  .transform((value, ctx) => {
    const match = MOBILE.exec(value.replace(SEPARATORS, ''));
    if (!match) {
      ctx.addIssue({
        code: 'custom',
        message: 'Số di động Việt Nam không hợp lệ',
      });
      return z.NEVER;
    }
    return `+84${match[1]}`;
  });

const label = z
  .string()
  .trim()
  .normalize('NFC')
  .min(1)
  .max(50)
  .regex(/^[^\p{Cc}\p{Cs}]+$/u, 'Nhãn chứa ký tự không hợp lệ')
  // Nhãn hiện trong nhật ký và trên app: không để số điện thoại lọt vào (khớp trigger database).
  // Kiểm trên bản NFKC để bắt cả chữ số toàn khổ (０９０...); giá trị lưu vẫn là NFC.
  .refine(
    (value) => value.normalize('NFKC').replace(/[^0-9]/g, '').length < 9,
    'Nhãn không được chứa số điện thoại',
  );

export const createAlertContactSchema = z.strictObject({
  label,
  phone: vietnamMobileSchema,
});
export type CreateAlertContact = z.infer<typeof createAlertContactSchema>;
