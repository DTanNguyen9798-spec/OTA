/**
 * Điều kiện "chuyển khoản chưa xác nhận" trên một dòng `payment_reviews r`: chờ duyệt, chờ duyệt
 * lại, hoặc duyệt không khớp. Dùng chung cho đối soát G2J, báo cáo theo kênh và báo cáo ngày.
 * Khoản đã hoàn hết bằng chuyển khoản (số phải nhận = 0) mà chưa nhận tiền thì không tính: không
 * thể duyệt `matched`. Đã nhận tiền thì vẫn tính.
 */
export const UNCONFIRMED_REVIEW = `(
  (r.status IN ('pending', 're_review')
    OR (r.status = 'reviewed' AND r.outcome <> 'matched'))
  AND NOT (COALESCE(r.received_vnd, 0) = 0
    AND (SELECT sum(rp.amount_vnd) FROM payments rp
      WHERE rp.method = 'banking'
        AND (rp.id = r.payment_id OR rp.corrects_id = r.payment_id)) = 0)
)`;
