-- Up Migration

-- Khách đặt trên app không có tài khoản: đơn gắn với bản băm SHA-256 của mã ẩn theo máy.
-- RIÊNG TƯ: không bao giờ lưu mã gốc.
ALTER TABLE bookings
  ADD COLUMN device_hash bytea
    CONSTRAINT bookings_device_hash_length CHECK (octet_length(device_hash) = 32),
  -- Khách đọc cho lễ tân khi nhận phòng.
  ADD COLUMN checkin_code text
    CONSTRAINT bookings_checkin_code_format CHECK (checkin_code ~ '^[0-9]{6}$'),
  -- Phân biệt "đơn đã đặt rồi huỷ" với "giữ chỗ bỏ ngang". Chỉ ghi cho đơn từ app.
  ADD COLUMN confirmed_at timestamptz,
  ADD CONSTRAINT bookings_device_has_checkin_code
    CHECK ((device_hash IS NULL) = (checkin_code IS NULL)),
  ADD CONSTRAINT bookings_device_is_direct
    CHECK (device_hash IS NULL OR channel_code = 'direct');

CREATE UNIQUE INDEX bookings_checkin_code_key ON bookings (hotel_id, checkin_code)
  WHERE checkin_code IS NOT NULL;
CREATE INDEX bookings_device_idx ON bookings (device_hash, created_at DESC)
  WHERE device_hash IS NOT NULL;

-- Mã check-in dùng để nhận phòng nên lấy từ bộ sinh ngẫu nhiên an toàn (gen_random_uuid),
-- không dùng random().
CREATE FUNCTION bookings_set_guest_fields() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' AND NEW.checkin_code IS NULL THEN
    LOOP
      NEW.checkin_code := lpad(
        ((('x' || left(gen_random_uuid()::text, 8))::bit(32)::bigint) % 1000000)::text, 6, '0'
      );
      EXIT WHEN NOT EXISTS (
        SELECT 1 FROM bookings
        WHERE hotel_id = NEW.hotel_id AND checkin_code = NEW.checkin_code
      );
    END LOOP;
  END IF;
  IF NEW.status = 'confirmed' AND NEW.confirmed_at IS NULL THEN
    NEW.confirmed_at := now();
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER bookings_set_guest_fields BEFORE INSERT OR UPDATE OF status ON bookings
  FOR EACH ROW WHEN (NEW.device_hash IS NOT NULL)
  EXECUTE FUNCTION bookings_set_guest_fields();

-- Down Migration

DROP TRIGGER bookings_set_guest_fields ON bookings;
DROP FUNCTION bookings_set_guest_fields();
DROP INDEX bookings_device_idx;
DROP INDEX bookings_checkin_code_key;
ALTER TABLE bookings
  DROP CONSTRAINT bookings_device_is_direct,
  DROP CONSTRAINT bookings_device_has_checkin_code,
  DROP COLUMN confirmed_at,
  DROP COLUMN checkin_code,
  DROP COLUMN device_hash;
