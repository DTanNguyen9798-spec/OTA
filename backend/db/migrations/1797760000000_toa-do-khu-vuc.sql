-- Up Migration

-- Toạ độ TÂM khu vực và toạ độ khách sạn, chỉ để tính khoảng cách từ tâm khu vực tới khách sạn
-- (distanceKm của app Khách). KHÔNG phải vị trí khách: app không gửi, server không lưu.
-- NULL = chưa có toạ độ thật; không tự điền, khi thiếu thì distanceKm là null.
ALTER TABLE areas
  ADD COLUMN center_lat double precision CHECK (center_lat BETWEEN -90 AND 90),
  ADD COLUMN center_lng double precision CHECK (center_lng BETWEEN -180 AND 180),
  ADD CONSTRAINT areas_center_both CHECK ((center_lat IS NULL) = (center_lng IS NULL));

ALTER TABLE hotels
  ADD COLUMN lat double precision CHECK (lat BETWEEN -90 AND 90),
  ADD COLUMN lng double precision CHECK (lng BETWEEN -180 AND 180),
  ADD CONSTRAINT hotels_coords_both CHECK ((lat IS NULL) = (lng IS NULL));

-- Down Migration

ALTER TABLE hotels
  DROP CONSTRAINT hotels_coords_both,
  DROP COLUMN lng,
  DROP COLUMN lat;
ALTER TABLE areas
  DROP CONSTRAINT areas_center_both,
  DROP COLUMN center_lng,
  DROP COLUMN center_lat;
