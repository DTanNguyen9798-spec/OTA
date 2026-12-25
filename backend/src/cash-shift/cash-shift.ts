import { z } from 'zod';
import { MAX_VND } from '../payment/payment.js';
import { idSchema } from '../staff/staff.schemas.js';

/**
 * Kết ca tiền mặt (câu 102: A; docs/nghiep-vu-khach-san.md mục 3 "Kết ca"). Mỗi khách sạn một
 * két đang mở; mọi số tiền là số nguyên VND, cận trên như khoản thu (trần kỹ thuật).
 */
const cashVnd = (label: string) =>
  z
    .int(`${label} phải là số nguyên VND`)
    .min(0, `${label} không được âm`)
    .max(MAX_VND, `${label} tối đa ${MAX_VND}`);

/** Lý do khoản chi: chỉ lưu ở bảng `cash_expenses`, không ghi vào nhật ký hay log. */
export const EXPENSE_REASON_MAX = 200;

export const recordExpenseSchema = z.strictObject({
  requestId: z.uuid('Mã yêu cầu không hợp lệ'),
  amountVnd: z
    .int('Số tiền phải là số nguyên VND')
    .min(1, 'Số tiền phải lớn hơn 0')
    .max(MAX_VND, `Số tiền tối đa ${MAX_VND}`),
  reason: z
    .string('Phải ghi lý do')
    .trim()
    .min(1, 'Phải ghi lý do')
    .max(EXPENSE_REASON_MAX, `Lý do tối đa ${EXPENSE_REASON_MAX} ký tự`)
    .regex(/^\P{Cc}+$/u, 'Lý do chứa ký tự không hợp lệ'),
});
export type RecordExpense = z.infer<typeof recordExpenseSchema>;

/**
 * `expected` là số người kết ca đang thấy (`GET /cash-shifts/current`). Két đã đổi (có khoản
 * mới, người khác vừa kết ca) thì 409 `cash_shift_changed`, không chốt số người đó chưa thấy.
 * `shiftId` `null` = lúc xem chưa có két mở.
 */
export const closeShiftSchema = z.strictObject({
  requestId: z.uuid('Mã yêu cầu không hợp lệ'),
  openingCashVnd: cashVnd('Tiền đầu ca'),
  countedCashVnd: cashVnd('Tiền đếm được'),
  expected: z.strictObject({
    shiftId: idSchema.nullable(),
    cashInVnd: z.int().min(0),
    cashOutVnd: z.int().min(0),
    expensesVnd: z.int().min(0),
  }),
});
export type CloseShift = z.infer<typeof closeShiftSchema>;

export const shiftsQuerySchema = z.object({
  limit: z.coerce.number().int().min(1).max(100).default(30),
  /** `seq` của phiếu cuối trang trước. */
  before: z
    .string()
    .regex(/^[0-9]{1,18}$/)
    .optional(),
});
export type ShiftsQuery = z.infer<typeof shiftsQuerySchema>;

export interface StaffRef {
  code: string;
  displayName: string;
}

export interface CashExpense {
  id: string;
  amountVnd: number;
  reason: string;
  createdAt: Date;
  createdBy: StaffRef;
  voidedAt: Date | null;
  voidedBy: StaffRef | null;
}

/** Két đang mở, chưa chốt: số lúc xem. */
export interface CurrentShift {
  /** `null` = chưa có két mở (chưa ghi tiền mặt hay khoản chi nào từ lần kết trước). */
  shift: { id: string; openedAt: Date } | null;
  /** Lần kết ca gần nhất của khách sạn. */
  previousClosedAt: Date | null;
  /** Tiền mặt thu vào. */
  cashInVnd: number;
  /** Hoàn, sửa bớt bằng tiền mặt (số dương). */
  cashOutVnd: number;
  /** Tổng khoản chi chưa huỷ. */
  expensesVnd: number;
  expenses: CashExpense[];
}

/** Phiếu kết ca. Đã chốt thì không sửa, không xoá. */
export interface ClosedShift {
  id: string;
  seq: number;
  openedAt: Date;
  closedAt: Date;
  closedBy: StaffRef;
  openingCashVnd: number;
  cashInVnd: number;
  cashOutVnd: number;
  expensesVnd: number;
  /** Đầu ca + thu − hoàn/sửa bớt − chi. */
  expectedCashVnd: number;
  countedCashVnd: number;
  /** Dương là thừa, âm là thiếu. */
  differenceVnd: number;
  /** Số khoản chi chưa huỷ. */
  expenseCount: number;
}

export interface ClosedShiftDetail extends ClosedShift {
  expenses: CashExpense[];
}
