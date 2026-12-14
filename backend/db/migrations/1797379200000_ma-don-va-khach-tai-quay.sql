-- Up Migration

-- Khách vào thẳng quầy, tách khỏi 'other' để báo cáo theo nguồn không lẫn.
INSERT INTO channels (code, name) VALUES ('walk_in', 'Tại quầy');

-- Kênh nào cấp mã đơn. Kênh nhắn tin không có mã, ghi vào dễ thành nick hay số điện thoại khách.
ALTER TABLE channels ADD COLUMN has_external_code boolean NOT NULL DEFAULT false;
UPDATE channels SET has_external_code = true
WHERE code IN ('g2j', 'ez_agoda', 'ez_booking', 'ez_trip', 'ez_tiket');

-- Mã đơn của mình, để lễ tân đọc và gõ. Bỏ 0 O 1 I L vì dễ nhầm.
-- Không phải mã bí mật: không dùng để nhận phòng hay đăng nhập.
CREATE FUNCTION random_booking_code() RETURNS text LANGUAGE sql VOLATILE AS $$
  SELECT string_agg(
    substr('ABCDEFGHJKMNPQRSTUVWXYZ23456789', 1 + floor(random() * 31)::int, 1), ''
  ) FROM generate_series(1, 6)
$$;

-- DEFAULT chỉ để cấp mã cho booking đã có; booking mới do trigger cấp.
ALTER TABLE bookings ADD COLUMN code text NOT NULL DEFAULT random_booking_code()
  CONSTRAINT bookings_code_format CHECK (code ~ '^[A-HJKMNP-Z2-9]{6}$');
ALTER TABLE bookings ALTER COLUMN code DROP DEFAULT;
CREATE UNIQUE INDEX bookings_code_key ON bookings (hotel_id, code);

CREATE FUNCTION bookings_set_code() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  LOOP
    NEW.code := random_booking_code();
    EXIT WHEN NOT EXISTS (
      SELECT 1 FROM bookings WHERE hotel_id = NEW.hotel_id AND code = NEW.code
    );
  END LOOP;
  RETURN NEW;
END $$;

CREATE TRIGGER bookings_set_code BEFORE INSERT ON bookings
  FOR EACH ROW WHEN (NEW.code IS NULL) EXECUTE FUNCTION bookings_set_code();

-- Trả phòng phải biết khách đã chuyển sang lượt khác chưa.
CREATE INDEX booking_rooms_moved_from_idx ON booking_rooms (moved_from_id)
  WHERE moved_from_id IS NOT NULL;

-- Down Migration

DROP INDEX booking_rooms_moved_from_idx;
DROP TRIGGER bookings_set_code ON bookings;
DROP FUNCTION bookings_set_code();
ALTER TABLE bookings DROP COLUMN code;
DROP FUNCTION random_booking_code();
ALTER TABLE channels DROP COLUMN has_external_code;
UPDATE bookings SET channel_code = 'other' WHERE channel_code = 'walk_in';
DELETE FROM channels WHERE code = 'walk_in';
