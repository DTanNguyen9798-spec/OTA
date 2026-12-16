import { describe, expect, it } from 'vitest';
import {
  approvePaymentsSchema,
  canReview,
  initialReviewStatus,
  outcomeAgrees,
  outcomeFromReceived,
  statusAfterAmountChange,
} from './payment-review.js';

describe('payment review', () => {
  it('chuyển khoản sau check-in vào thẳng đối soát, còn lại chờ duyệt', () => {
    expect(
      initialReviewStatus({ method: 'banking', checkedInBeforePayment: true }),
    ).toBe('reconciled_direct');
    expect(
      initialReviewStatus({ method: 'banking', checkedInBeforePayment: false }),
    ).toBe('pending');
    expect(
      initialReviewStatus({ method: 'cash', checkedInBeforePayment: false }),
    ).toBeNull();
  });

  it('sửa tiền sau khi duyệt thì chờ duyệt lại', () => {
    expect(statusAfterAmountChange('reviewed')).toBe('re_review');
    expect(statusAfterAmountChange('pending')).toBe('pending');
  });

  it('suy kết quả từ thực nhận', () => {
    expect(outcomeFromReceived(500_000, 500_000)).toBe('matched');
    expect(outcomeFromReceived(500_000, 450_000)).toBe('mismatched');
    expect(outcomeFromReceived(500_000, 0)).toBe('not_received');
  });

  it('kết quả chọn phải khớp thực nhận, huỷ booking thì nhận mọi số', () => {
    expect(outcomeAgrees('matched', 500_000, 500_000)).toBe(true);
    expect(outcomeAgrees('matched', 500_000, 450_000)).toBe(false);
    expect(outcomeAgrees('mismatched', 500_000, 500_000)).toBe(false);
    expect(outcomeAgrees('mismatched', 500_000, 600_000)).toBe(true);
    expect(outcomeAgrees('mismatched', 500_000, 0)).toBe(false);
    expect(outcomeAgrees('not_received', 500_000, 0)).toBe(true);
    expect(outcomeAgrees('cancelled', 500_000, 0)).toBe(true);
    expect(outcomeAgrees('cancelled', 500_000, 500_000)).toBe(true);
  });

  it('vào thẳng đối soát thì không duyệt; đã duyệt vẫn duyệt lại được', () => {
    expect(canReview('reconciled_direct')).toBe(false);
    expect(canReview('pending')).toBe(true);
    expect(canReview('re_review')).toBe(true);
    expect(canReview('reviewed')).toBe(true);
  });

  it('kiểm tra dữ liệu duyệt', () => {
    const base = { requestId: '7d9f2c1e-3b4a-4c5d-8e6f-1a2b3c4d5e6f' };
    expect(
      approvePaymentsSchema.safeParse({
        ...base,
        items: [{ paymentId: '1', receivedVnd: 10, outcome: 'not_received' }],
      }).success,
    ).toBe(false);
    expect(
      approvePaymentsSchema.safeParse({ ...base, items: [] }).success,
    ).toBe(false);
  });
});
