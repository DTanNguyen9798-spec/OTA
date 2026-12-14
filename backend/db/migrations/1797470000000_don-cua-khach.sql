-- Up Migration

-- Khách đặt trên app không có tài khoản: đơn gắn với bản băm SHA-256 của mã ẩn theo máy.
-- RIÊNG TƯ: không bao giờ lưu mã gốc.
ALTER TABLE bookings
  ADD COLUMN device_hash bytea
    CONSTRAINT bookings_device_hash_length CHECK (octet_length(device_hash) = 32),
  -- Khách đọc cho lễ tân khi nhận phòng. Chỉ có từ lúc đơn được xác nhận.
  ADD COLUMN checkin_code text
    CONSTRAINT bookings_checkin_code_format CHECK (checkin_code ~ '^[0-9]{6}$'),
  -- Phân biệt "đơn đã đặt rồi huỷ" với "giữ chỗ bỏ ngang". Chỉ ghi cho đơn từ app.
  ADD COLUMN confirmed_at timestamptz,
  ADD CONSTRAINT bookings_device_has_checkin_code
    CHECK ((checkin_code IS NOT NULL) = (device_hash IS NOT NULL AND confirmed_at IS NOT NULL)),
  ADD CONSTRAINT bookings_device_is_direct
    CHECK (device_hash IS NULL OR channel_code = 'direct');

-- Chỉ tính đơn còn hiệu lực: đơn huỷ vẫn hiện mã cũ cho khách xem nhưng không chiếm mã nữa
-- ('cancelled' không quay lại 'confirmed'). Đơn đã trả phòng vẫn 'confirmed' nên vẫn giữ mã.
CREATE UNIQUE INDEX bookings_checkin_code_key ON bookings (hotel_id, checkin_code)
  WHERE checkin_code IS NOT NULL AND status = 'confirmed';
CREATE INDEX bookings_device_idx ON bookings (device_hash, created_at DESC)
  WHERE device_hash IS NOT NULL;

-- Mã check-in dùng để nhận phòng nên lấy từ bộ sinh ngẫu nhiên an toàn (gen_random_uuid),
-- không dùng random().
CREATE FUNCTION new_checkin_code() RETURNS text LANGUAGE sql VOLATILE AS $$
  SELECT lpad(
    ((('x' || left(gen_random_uuid()::text, 8))::bit(32)::bigint) % 1000000)::text, 6, '0'
  )
$$;

-- Cấp mã lúc xác nhận, KHÔNG cấp lúc giữ chỗ: giữ chỗ không cần cọc, cấp sớm thì kẻ giữ ảo
-- dùng hết mã của khách sạn.
CREATE FUNCTION bookings_set_guest_fields() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  candidate text;
BEGIN
  NEW.confirmed_at := now();
  -- Có giới hạn để không bao giờ lặp mãi trong lúc đang giữ khoá.
  FOR attempt IN 1..20 LOOP
    candidate := new_checkin_code();
    -- Đơn khác đang xác nhận với đúng mã này thì lấy mã khác, không chờ. Phải khoá trước rồi
    -- mới tìm, ở hai câu lệnh riêng, để thấy được đơn vừa commit.
    CONTINUE WHEN NOT pg_try_advisory_xact_lock(
      hashtextextended('checkin:' || NEW.hotel_id || ':' || candidate, 0)
    );
    CONTINUE WHEN EXISTS (
      SELECT 1 FROM bookings
      WHERE hotel_id = NEW.hotel_id AND checkin_code = candidate AND status = 'confirmed'
    );
    NEW.checkin_code := candidate;
    RETURN NEW;
  END LOOP;
  RAISE EXCEPTION 'Khong tim duoc ma check-in con trong'
    USING ERRCODE = 'program_limit_exceeded', CONSTRAINT = 'bookings_checkin_code_available';
END $$;

CREATE TRIGGER bookings_set_guest_fields BEFORE INSERT OR UPDATE OF status ON bookings
  FOR EACH ROW
  WHEN (NEW.device_hash IS NOT NULL AND NEW.status = 'confirmed' AND NEW.confirmed_at IS NULL)
  EXECUTE FUNCTION bookings_set_guest_fields();

-- Down Migration

DROP TRIGGER bookings_set_guest_fields ON bookings;
DROP FUNCTION bookings_set_guest_fields();
DROP FUNCTION IF EXISTS new_checkin_code();
DROP INDEX bookings_device_idx;
DROP INDEX bookings_checkin_code_key;
ALTER TABLE bookings
  DROP CONSTRAINT bookings_device_is_direct,
  DROP CONSTRAINT bookings_device_has_checkin_code,
  DROP COLUMN confirmed_at,
  DROP COLUMN checkin_code,
  DROP COLUMN device_hash;
