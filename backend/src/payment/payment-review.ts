import { z } from 'zod';
import { idSchema } from '../staff/staff.schemas.js';
import { MAX_VND } from './payment.js';

/**
 * Hàng chờ duyệt chuyển khoản (docs/nghiep-vu-khach-san.md, mục 3 "Duyệt chuyển khoản").
 * Chỉ Chủ hoặc người được cấp `approve_payments` duyệt (StaffPolicy.approvePayments).
 */
export const REVIEW_OUTCOMES = ['matched', 'mismatched', 'not_received', 'cancelled'] as const;
export type ReviewOutcome = (typeof REVIEW_OUTCOMES)[number];

/** Nhãn hiển thị đúng theo tài liệu nghiệp vụ. */
export const REVIEW_OUTCOME_LABELS: Record<ReviewOutcome, string> = {
  matched: 'Đã khớp',
  mismatched: 'Lệch tiền',
  not_received: 'Chưa thấy tiền',
  cancelled: 'Không nhận tiền – Đã hủy booking',
};

export const REVIEW_STATUSES = ['pending', 'reviewed', 'reconciled_direct', 're_review'] as const;
export type ReviewStatus = (typeof REVIEW_STATUSES)[number];

/**
 * Chốt 15/12/2026: khách đã check-in rồi mới thanh toán (chuyển khoản) thì vào thẳng đối soát;
 * mọi trường hợp chuyển khoản khác vào hàng chờ duyệt. Tiền mặt không qua hàng chờ.
 */
export function initialReviewStatus(input: {
  method: 'banking' | 'cash';
  checkedInBeforePayment: boolean;
}): ReviewStatus | null {
  if (input.method !== 'banking') return null;
  return input.checkedInBeforePayment ? 'reconciled_direct' : 'pending';
}

/** Lễ tân sửa số tiền sau khi đã duyệt thì về `Chờ duyệt lại`. */
export function statusAfterAmountChange(current: ReviewStatus): ReviewStatus {
  return current === 'reviewed' ? 're_review' : current;
}

/** Kết quả suy từ thực nhận khi người duyệt không chọn huỷ/chưa thấy tiền. */
export function outcomeFromReceived(expectedVnd: number, receivedVnd: number): ReviewOutcome {
  if (receivedVnd === 0) return 'not_received';
  return receivedVnd === expectedVnd ? 'matched' : 'mismatched';
}

const reviewItem = z
  .strictObject({
    paymentId: idSchema,
    receivedVnd: z.int('Thực nhận phải là số nguyên VND').min(0).max(MAX_VND),
    outcome: z.enum(REVIEW_OUTCOMES),
    note: z.string().trim().max(500).optional(),
  })
  .refine((r) => r.outcome !== 'not_received' || r.receivedVnd === 0, {
    message: 'Chưa thấy tiền thì thực nhận phải là 0',
  })
  .refine((r) => r.outcome !== 'matched' || r.receivedVnd > 0, {
    message: 'Đã khớp thì thực nhận phải lớn hơn 0',
  });

/** Duyệt hàng loạt; `requestId` chống bấm hai lần ghi trùng nhật ký (chỉ thêm). */
export const approvePaymentsSchema = z.strictObject({
  requestId: z.uuid('Mã yêu cầu không hợp lệ'),
  items: z.array(reviewItem).min(1).max(200),
});
export type ApprovePayments = z.infer<typeof approvePaymentsSchema>;
