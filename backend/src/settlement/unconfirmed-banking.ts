/**
 * Trên một dòng `payment_reviews r`: chờ duyệt, chờ duyệt lại, hoặc duyệt không khớp, kể cả khi
 * khoản đã hoàn/sửa hết. Báo cáo ngày dùng vì so với số thu vào chưa trừ hoàn/sửa bớt.
 */
export const REVIEW_NOT_MATCHED = `(r.status IN ('pending', 're_review')
    OR (r.status = 'reviewed' AND r.outcome <> 'matched'))`;

/**
 * Như `REVIEW_NOT_MATCHED`, trừ khoản đã hoàn hết mà chưa nhận tiền. Dùng cho đối soát G2J và báo cáo theo kênh.
 * Khoản đã hoàn hết bằng chuyển khoản (số phải nhận = 0) mà chưa nhận tiền thì không tính: không
 * thể duyệt `matched`. Đã nhận tiền thì vẫn tính.
 */
export const UNCONFIRMED_REVIEW = `(
  ${REVIEW_NOT_MATCHED}
  AND NOT (COALESCE(r.received_vnd, 0) = 0
    AND (SELECT sum(rp.amount_vnd) FROM payments rp
      WHERE rp.method = 'banking'
        AND (rp.id = r.payment_id OR rp.corrects_id = r.payment_id)) = 0)
)`;
