import { z } from 'zod';

const monthMessage = { message: 'Tháng dạng YYYY-MM, năm 2000–2099' };
const fromMessage = { message: 'Ngày đầu kỳ dạng YYYY-MM-DD, năm 2000–2099' };

export const locksQuerySchema = z.strictObject({
  month: z
    .string(monthMessage)
    .regex(/^20\d{2}-(0[1-9]|1[0-2])$/, monthMessage),
});
export type LocksQuery = z.infer<typeof locksQuerySchema>;

/** Kỳ nào do điều khoản kênh quyết định: app chỉ gửi ngày đầu của kỳ đang hiện. */
export const lockPeriodSchema = z.strictObject({
  channelCode: z.string().min(1).max(64),
  from: z.iso.date(fromMessage).regex(/^20/, fromMessage),
});
export type LockPeriod = z.infer<typeof lockPeriodSchema>;

export const unlockPeriodSchema = lockPeriodSchema.extend({
  reason: z
    .string()
    .trim()
    .min(1, 'Phải ghi lý do')
    .max(500)
    .regex(/^\P{Cc}+$/u, 'Lý do chứa ký tự không hợp lệ'),
});
export type UnlockPeriod = z.infer<typeof unlockPeriodSchema>;

export interface SettlementPeriodRow {
  channelCode: string;
  channelName: string;
  /** `YYYY-MM-DD`, tính cả hai đầu. */
  from: string;
  to: string;
  /** Kỳ đã hết: mới khoá được. */
  ended: boolean;
  /** Đơn trong kỳ có số tính vào đối soát. */
  counted: number;
  /** Đơn đã xác nhận mà chưa kết thúc: còn đơn này thì chưa khoá được. */
  open: number;
  /** Đơn chưa có quy tắc hoặc thiếu giá: khoá được nhưng số không vào tổng. */
  needsReview: number;
  lockedAt: Date | null;
  /** Mã nhân viên đã khoá. */
  lockedBy: string | null;
}
