-- Up Migration

-- Số đo nhận đơn (backend/src/alert/ack-stats.ts) lọc `hotel_id = $1 AND waiting_since >= mốc`.
-- Chỉ mục cũ chỉ có (escalate_at) và (hotel_id) một phần theo status = 'waiting', không phục vụ
-- được truy vấn này nên phải quét cả bảng. Cột bằng đứng trước, cột khoảng đứng sau.
CREATE INDEX booking_acks_hotel_waiting_since_idx ON booking_acks (hotel_id, waiting_since);

-- Down Migration

DROP INDEX booking_acks_hotel_waiting_since_idx;
