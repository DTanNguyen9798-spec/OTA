import { z } from 'zod';
import { confirmEndedPeriodSchema } from '../settlement/settlement-period.js';
import { idSchema } from '../staff/staff.schemas.js';

/**
 * Giá thật và khoản khách sạn thu tại quầy (docs/nghiep-vu-khach-san.md, mục 3 và 8).
 * Mọi số tiền là số nguyên VND. Cận trên 1 tỷ là trần kỹ thuật chống gõ nhầm (như bảng giá),
 * chủ dự án chưa chốt.
 */
export const MAX_VND = 1_000_000_000;

const vnd = (label: string) =>
  z
    .int(`${label} phải là số nguyên VND`)
    .min(0, `${label} không được âm`)
    .max(MAX_VND, `${label} tối đa ${MAX_VND}`);
const positiveVnd = z
  .int('Số tiền phải là số nguyên VND')
  .min(1, 'Số tiền phải lớn hơn 0')
  .max(MAX_VND, `Số tiền tối đa ${MAX_VND}`);

const seenVnd = z.int().min(0).nullable();

/**
 * Gửi đủ ba trường. `null` = chưa biết (không điền 0 thay cho chưa biết). App không tự
 * suy ra phần khách sạn giảm hay kênh bù: quầy ghi đúng số đã biết (câu hỏi 11, 12 mục 10).
 * `expected` = ba số người sửa đang thấy; giá đã đổi thì 409 `price_changed`. App cũ không
 * gửi: không kiểm.
 */
export const setPriceSchema = z
  .strictObject({
    listPriceVnd: vnd('Giá thật').nullable(),
    hotelDiscountVnd: vnd('Khách sạn giảm').nullable(),
    channelDiscountVnd: vnd('Kênh bù').nullable(),
    expected: z
      .strictObject({
        listPriceVnd: seenVnd,
        hotelDiscountVnd: seenVnd,
        channelDiscountVnd: seenVnd,
      })
      .optional(),
    confirmEndedPeriod: confirmEndedPeriodSchema,
  })
  .refine(
    (p) =>
      p.listPriceVnd === null ||
      (p.hotelDiscountVnd ?? 0) + (p.channelDiscountVnd ?? 0) <= p.listPriceVnd,
    { message: 'Tổng giảm không được lớn hơn giá thật' },
  );
export type SetPrice = z.infer<typeof setPriceSchema>;

export const PAYMENT_KINDS = ['booking', 'extra'] as const;
export const PAYMENT_METHODS = ['banking', 'cash'] as const;

/** `requestId` do app sinh: gửi lại cùng mã (bấm hai lần, mất mạng) không ghi trùng. */
export const recordPaymentSchema = z.strictObject({
  requestId: z.uuid('Mã yêu cầu không hợp lệ'),
  kind: z.enum(PAYMENT_KINDS),
  method: z.enum(PAYMENT_METHODS),
  amountVnd: positiveVnd,
  confirmEndedPeriod: confirmEndedPeriodSchema,
});
export type RecordPayment = z.infer<typeof recordPaymentSchema>;

/** Hoàn hoặc sửa bớt một khoản đã ghi: `amountVnd` là số dương, lưu thành số âm. */
export const correctPaymentSchema = z.strictObject({
  requestId: z.uuid('Mã yêu cầu không hợp lệ'),
  correctsId: idSchema,
  method: z.enum(PAYMENT_METHODS),
  amountVnd: positiveVnd,
  confirmEndedPeriod: confirmEndedPeriodSchema,
});
export type CorrectPayment = z.infer<typeof correctPaymentSchema>;

export interface BookingPrice {
  listPriceVnd: number | null;
  hotelDiscountVnd: number | null;
  channelDiscountVnd: number | null;
  /** Database tự tính: giá thật - khách sạn giảm - kênh bù. */
  guestTotalVnd: number | null;
}

export interface PaymentRow {
  id: string;
  kind: (typeof PAYMENT_KINDS)[number];
  method: (typeof PAYMENT_METHODS)[number];
  /** Âm = hoàn/sửa bớt, khi đó `correctsId` trỏ về khoản gốc. */
  amountVnd: number;
  correctsId: string | null;
  requestId: string;
  createdAt: Date;
}

export interface BookingPayments {
  price: BookingPrice;
  payments: PaymentRow[];
  /** Tổng đã thu (sau hoàn/sửa) theo loại. */
  collected: { bookingVnd: number; extraVnd: number };
}
