import { z } from 'zod';
import { idSchema } from '../staff/staff.schemas.js';
import { MAX_VND } from './payment.js';

/**
 * Hàng chờ duyệt chuyển khoản (docs/nghiep-vu-khach-san.md, mục 3 "Duyệt chuyển khoản").
 * Chỉ Chủ hoặc người được cấp `approve_payments` duyệt (StaffPolicy.approvePayments).
 */
export const REVIEW_OUTCOMES = [
  'matched',
  'mismatched',
  'not_received',
  'cancelled',
] as const;
export type ReviewOutcome = (typeof REVIEW_OUTCOMES)[number];

/** Nhãn hiển thị đúng theo tài liệu nghiệp vụ. */
export const REVIEW_OUTCOME_LABELS: Record<ReviewOutcome, string> = {
  matched: 'Đã khớp',
  mismatched: 'Lệch tiền',
  not_received: 'Chưa thấy tiền',
  cancelled: 'Không nhận tiền – Đã hủy booking',
};

export const REVIEW_STATUSES = [
  'pending',
  'reviewed',
  'reconciled_direct',
  're_review',
] as const;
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
export function outcomeFromReceived(
  expectedVnd: number,
  receivedVnd: number,
): ReviewOutcome {
  if (receivedVnd === 0) return 'not_received';
  return receivedVnd === expectedVnd ? 'matched' : 'mismatched';
}

/**
 * Duyệt được khi đang chờ, chờ duyệt lại, hoặc duyệt lại khoản đã duyệt (vd. "Chưa thấy
 * tiền" rồi tiền về). Khoản vào thẳng đối soát thì không qua hàng chờ.
 */
export function canReview(status: ReviewStatus): boolean {
  return status !== 'reconciled_direct';
}

/**
 * Kết quả người duyệt chọn phải khớp với thực nhận: `Đã khớp`, `Lệch tiền`, `Chưa thấy tiền`
 * suy được từ số; `Không nhận tiền – Đã hủy booking` là quyết định của người duyệt, nhận
 * mọi số.
 */
export function outcomeAgrees(
  outcome: ReviewOutcome,
  expectedVnd: number,
  receivedVnd: number,
): boolean {
  if (outcome === 'cancelled') return true;
  return outcomeFromReceived(expectedVnd, receivedVnd) === outcome;
}

/** Hàng chờ mặc định: chờ duyệt và chờ duyệt lại. */
export const reviewQueueSchema = z.strictObject({
  status: z.enum(REVIEW_STATUSES).optional(),
});
export type ReviewQueueQuery = z.infer<typeof reviewQueueSchema>;

/** Trần kỹ thuật một lần tải. Quá thì cắt và gửi header `X-Truncated: true`. */
export const REVIEW_QUEUE_LIMIT = 500;

export interface ReviewQueueItem {
  paymentId: string;
  bookingId: string;
  bookingCode: string;
  channelCode: string;
  externalCode: string | null;
  kind: 'booking' | 'extra';
  status: ReviewStatus;
  /** Số ghi lúc thu. */
  amountVnd: number;
  /** Số phải nhận bây giờ: khoản gốc + các lần sửa bớt bằng chuyển khoản. */
  expectedVnd: number;
  recordedAt: Date;
  /** Lần duyệt gần nhất, null nếu chưa duyệt lần nào. */
  outcome: ReviewOutcome | null;
  receivedVnd: number | null;
  reviewedAt: Date | null;
}

export interface ReviewResult {
  paymentId: string;
  bookingId: string;
  outcome: ReviewOutcome;
  receivedVnd: number;
  expectedVnd: number;
  reviewedAt: Date;
}

const reviewItem = z
  .strictObject({
    paymentId: idSchema,
    receivedVnd: z.int('Thực nhận phải là số nguyên VND').min(0).max(MAX_VND),
    outcome: z.enum(REVIEW_OUTCOMES),
    // Ghi chú được xuống dòng; ký tự điều khiển khác (vd. NUL) thì PostgreSQL không lưu được.
    note: z
      .string()
      .trim()
      .max(500)
      .regex(
        /^(?:[^\p{Cc}\p{Cs}]|[\n\r\t])*$/u,
        'Ghi chú chứa ký tự không hợp lệ',
      )
      .optional(),
    /**
     * Lần duyệt trước và số phải nhận mà người duyệt đang thấy (`null` = chưa duyệt lần
     * nào). Khác số trong database thì 409 `review_changed`. App cũ không gửi: không kiểm.
     */
    expectedReviewedAt: z.iso.datetime({ offset: true }).nullable().optional(),
    expectedVnd: z.int().min(0).optional(),
  })
  .refine((r) => r.outcome !== 'not_received' || r.receivedVnd === 0, {
    message: 'Chưa thấy tiền thì thực nhận phải là 0',
  })
  .refine((r) => r.outcome !== 'matched' || r.receivedVnd > 0, {
    message: 'Đã khớp thì thực nhận phải lớn hơn 0',
  });

/**
 * Khoản đã đổi so với lúc người duyệt xem. Giờ so tới mili giây: database giữ micro giây,
 * JSON chỉ có mili giây.
 */
export function reviewChanged(
  seen: { expectedReviewedAt?: string | null; expectedVnd?: number },
  current: { reviewedAt: Date | null; expectedVnd: number },
): boolean {
  const { expectedReviewedAt: at, expectedVnd } = seen;
  if (expectedVnd !== undefined && expectedVnd !== current.expectedVnd) {
    return true;
  }
  if (at === undefined) return false;
  const seenMs = at === null ? null : new Date(at).getTime();
  return seenMs !== (current.reviewedAt?.getTime() ?? null);
}

/** Duyệt hàng loạt; `requestId` chống bấm hai lần ghi trùng nhật ký (chỉ thêm). */
export const approvePaymentsSchema = z.strictObject({
  requestId: z.uuid('Mã yêu cầu không hợp lệ'),
  items: z.array(reviewItem).min(1).max(200),
});
export type ApprovePayments = z.infer<typeof approvePaymentsSchema>;
