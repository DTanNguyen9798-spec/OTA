-- Up Migration

-- Danh sách "Đã duyệt" xếp theo lúc duyệt, mới trước; chỉ mục hàng chờ không phủ trạng thái này.
CREATE INDEX payment_reviews_reviewed_idx
  ON payment_reviews (hotel_id, reviewed_at DESC, payment_id)
  WHERE status = 'reviewed';

-- Down Migration

DROP INDEX payment_reviews_reviewed_idx;
