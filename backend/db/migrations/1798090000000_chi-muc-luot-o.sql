-- Up Migration

-- Chỉ mục cho các màn đọc lượt ở, để tốc độ không giảm theo số đơn cũ. App Đối tác tải lại sơ
-- đồ phòng và danh sách đơn mỗi 20 giây trên từng máy, nên hai chỗ này chạy nhiều nhất.

-- Lượt chưa chốt của khách sạn: lọc `unsettled` và khách đang ở quá giờ.
CREATE INDEX booking_rooms_open_end_idx ON booking_rooms (hotel_id, ends_at)
  WHERE status IN ('reserved', 'checked_in');
-- Lượt đang ở và lượt kế tiếp của từng phòng: sơ đồ phòng.
CREATE INDEX booking_rooms_open_room_idx ON booking_rooms (room_id, status, starts_at)
  WHERE status IN ('reserved', 'checked_in');
-- Giờ ra thật, chưa trả thì giờ ra hẹn: danh sách đơn theo khoảng giờ, đối soát theo ngày ra.
-- Truy vấn phải viết đúng biểu thức này thì chỉ mục mới được dùng.
CREATE INDEX booking_rooms_left_idx
  ON booking_rooms (hotel_id, (COALESCE(checked_out_at, ends_at)));

-- Down Migration

DROP INDEX booking_rooms_left_idx;
DROP INDEX booking_rooms_open_room_idx;
DROP INDEX booking_rooms_open_end_idx;
