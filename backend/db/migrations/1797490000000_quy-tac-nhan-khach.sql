-- Up Migration

-- Ba quy tắc nhận khách đặt trên app, từng khách sạn tự cài (chủ dự án chốt 14/12/2026).
-- Mặc định: theo ngày vào trễ tới 03:00 sáng, theo giờ tối đa 8 giờ, đặt trước 3 ngày.
-- Cùng nghĩa với `BookingRules` của app Khách. Nhân viên đặt tại quầy không bị giới hạn.
ALTER TABLE hotels
  -- "Theo ngày": giờ vào trễ nhất, đếm từ 00:00 của ngày đặt (27 = 03:00 sáng hôm sau).
  -- Từ 14 (giờ vào theo ngày) tới 35 (11:00 sáng hôm sau, trước giờ trả phòng 12:00).
  ADD COLUMN guest_day_last_start_hour smallint NOT NULL DEFAULT 27
    CONSTRAINT hotels_guest_day_last_start_hour CHECK (guest_day_last_start_hour BETWEEN 14 AND 35),
  -- "Theo giờ": số giờ tối đa một lượt.
  ADD COLUMN guest_max_hours smallint NOT NULL DEFAULT 8
    CONSTRAINT hotels_guest_max_hours CHECK (guest_max_hours BETWEEN 1 AND 24),
  -- Số ngày đặt trước được, tính cả hôm nay.
  ADD COLUMN guest_bookable_days smallint NOT NULL DEFAULT 3
    CONSTRAINT hotels_guest_bookable_days CHECK (guest_bookable_days BETWEEN 1 AND 30);

-- Down Migration

ALTER TABLE hotels
  DROP COLUMN guest_bookable_days,
  DROP COLUMN guest_max_hours,
  DROP COLUMN guest_day_last_start_hour;
