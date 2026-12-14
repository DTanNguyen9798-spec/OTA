-- Up Migration

-- Cần cho ràng buộc EXCLUDE kết hợp uuid (=) với khoảng thời gian (&&).
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- ---------------------------------------------------------------------------
-- Khách sạn, hạng phòng, phòng
-- ---------------------------------------------------------------------------
CREATE TABLE hotels (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (btrim(name) <> ''),
  timezone text NOT NULL DEFAULT 'Asia/Ho_Chi_Minh',
  -- TBD: chờ chủ dự án chốt số phút dọn phòng. 0 = chưa áp dụng.
  cleaning_minutes integer NOT NULL DEFAULT 0 CHECK (cleaning_minutes BETWEEN 0 AND 1440),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE room_types (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  code text NOT NULL CHECK (code ~ '^[A-Z][A-Z0-9_]*$'),
  name text NOT NULL CHECK (btrim(name) <> ''),
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (hotel_id, code),
  -- Đích của khoá ngoại kép: chặn trỏ nhầm sang khách sạn khác.
  UNIQUE (id, hotel_id)
);

CREATE TABLE rooms (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  room_type_id uuid NOT NULL,
  code text NOT NULL CHECK (code ~ '^[A-Z0-9-]+$'),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (hotel_id, code),
  UNIQUE (id, hotel_id),
  FOREIGN KEY (room_type_id, hotel_id) REFERENCES room_types (id, hotel_id)
);
CREATE INDEX rooms_room_type_idx ON rooms (room_type_id);

-- ---------------------------------------------------------------------------
-- Booking
-- ---------------------------------------------------------------------------
CREATE TABLE channels (
  code text PRIMARY KEY CHECK (code ~ '^[a-z][a-z0-9_]*$'),
  name text NOT NULL
);

INSERT INTO channels (code, name) VALUES
  ('direct', 'Đặt trực tiếp trên app/web'),
  ('zalo', 'Zalo'),
  ('facebook', 'Facebook'),
  ('g2j', 'G2J'),
  ('ez_agoda', 'EZ Agoda'),
  ('ez_booking', 'EZ Booking'),
  ('ez_trip', 'EZ Trip'),
  ('ez_tiket', 'EZ Tiket'),
  ('other', 'Khác');

CREATE TABLE bookings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  channel_code text NOT NULL REFERENCES channels (code),
  -- Mã đơn do kênh cấp. Nick Zalo/Facebook để ở guest_nickname, không để ở đây.
  external_code text CHECK (btrim(external_code) <> ''),
  -- Trigger bookings_nickname_no_phone chặn dán số điện thoại vào đây.
  guest_nickname text,
  status text NOT NULL DEFAULT 'confirmed'
    CHECK (status IN ('held', 'confirmed', 'cancelled', 'expired')),
  hold_expires_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (id, hotel_id),
  CHECK (status <> 'held' OR hold_expires_at IS NOT NULL)
);
COMMENT ON COLUMN bookings.guest_nickname IS
  'Chỉ biệt danh. Họ tên, điện thoại, giấy tờ nằm ở hồ sơ lưu trú mã hoá riêng.';

-- Một đơn của kênh gửi về hai lần không tạo thành hai booking.
CREATE UNIQUE INDEX bookings_external_code_key
  ON bookings (hotel_id, channel_code, external_code)
  WHERE external_code IS NOT NULL;
CREATE INDEX bookings_hold_expiry_idx ON bookings (hold_expires_at) WHERE status = 'held';

-- Mỗi phòng trong booking là một dòng; booking 3 phòng có 3 dòng.
CREATE TABLE booking_rooms (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  booking_id uuid NOT NULL,
  -- Hạng đã bán. Phòng thực tế có thể khác hạng khi khách được nâng hạng.
  room_type_id uuid NOT NULL,
  room_id uuid,
  -- Khách chuyển phòng giữa chừng: lượt cũ đóng lại, lượt mới trỏ về lượt cũ.
  moved_from_id uuid REFERENCES booking_rooms (id),
  stay_type text NOT NULL CHECK (stay_type IN ('hour', 'night', 'day')),
  status text NOT NULL DEFAULT 'reserved'
    CHECK (status IN ('reserved', 'checked_in', 'checked_out', 'cancelled', 'no_show')),
  starts_at timestamptz NOT NULL,
  ends_at timestamptz NOT NULL,
  checked_in_at timestamptz,
  checked_out_at timestamptz,
  -- Bỏ trống khi thêm thì lấy theo khách sạn. Chụp lại để đổi cấu hình không làm dịch booking cũ.
  cleaning_minutes integer NOT NULL CHECK (cleaning_minutes BETWEEN 0 AND 1440),
  -- Khoảng phòng bị chiếm, do trigger tính. Không ghi tay.
  occupied tstzrange NOT NULL,
  price_vnd bigint CHECK (price_vnd >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),

  FOREIGN KEY (booking_id, hotel_id) REFERENCES bookings (id, hotel_id),
  FOREIGN KEY (room_type_id, hotel_id) REFERENCES room_types (id, hotel_id),
  FOREIGN KEY (room_id, hotel_id) REFERENCES rooms (id, hotel_id),

  CHECK (ends_at > starts_at),
  -- Chặn gõ nhầm năm. 366 ngày là trần kỹ thuật, không phải quy định của khách sạn.
  CONSTRAINT booking_rooms_max_length CHECK (
    isfinite(starts_at) AND isfinite(ends_at) AND ends_at <= starts_at + interval '366 days'
  ),
  -- Nhận phòng sau giờ ra thì khoảng chiếm phòng sẽ rỗng: phải dời ends_at trước.
  CONSTRAINT booking_rooms_check_in_before_end CHECK (checked_in_at < ends_at),
  -- Chặn gõ nhầm ngày. 1 ngày là trần kỹ thuật, không phải quy định của khách sạn.
  CONSTRAINT booking_rooms_check_in_not_too_early CHECK (
    checked_in_at >= starts_at - interval '1 day'
  ),
  CHECK (checked_out_at >= checked_in_at),
  CONSTRAINT booking_rooms_stay_fields CHECK (
    CASE status
      WHEN 'checked_in' THEN
        room_id IS NOT NULL AND checked_in_at IS NOT NULL AND checked_out_at IS NULL
      WHEN 'checked_out' THEN
        room_id IS NOT NULL AND checked_in_at IS NOT NULL AND checked_out_at IS NOT NULL
      ELSE checked_in_at IS NULL AND checked_out_at IS NULL
    END
  ),

  -- CHỐNG TRÙNG PHÒNG: cùng một phòng không thể có hai lượt giao nhau về thời gian.
  -- Khoảng dạng [vào, ra): khách ra 12:00 và khách vào 12:00 là hợp lệ.
  CONSTRAINT booking_rooms_no_overlap EXCLUDE USING gist (
    room_id WITH =,
    occupied WITH &&
  ) WHERE (room_id IS NOT NULL AND status IN ('reserved', 'checked_in', 'checked_out'))
);

-- Khách trước ở quá giờ chưa trả phòng thì không nhận khách sau vào phòng đó.
CREATE UNIQUE INDEX booking_rooms_one_guest_in_room
  ON booking_rooms (room_id) WHERE status = 'checked_in';
CREATE INDEX booking_rooms_booking_idx ON booking_rooms (booking_id);
CREATE INDEX booking_rooms_schedule_idx ON booking_rooms (hotel_id, starts_at);
CREATE INDEX booking_rooms_room_type_idx ON booking_rooms (room_type_id);

-- ---------------------------------------------------------------------------
-- Trigger
-- ---------------------------------------------------------------------------
CREATE FUNCTION set_updated_at() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END $$;

CREATE TRIGGER hotels_updated_at BEFORE UPDATE ON hotels
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER room_types_updated_at BEFORE UPDATE ON room_types
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER rooms_updated_at BEFORE UPDATE ON rooms
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER bookings_updated_at BEFORE UPDATE ON bookings
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER booking_rooms_updated_at BEFORE UPDATE ON booking_rooms
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Chặn số điện thoại trong biệt danh. Dùng trigger thay cho CHECK vì khi CHECK từ chối,
-- PostgreSQL ghi nguyên cả dòng, gồm chính số điện thoại đó, vào log và vào lỗi trả về.
CREATE FUNCTION bookings_check_nickname() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.guest_nickname ~ '([0-9][ .-]?){9,}' THEN
    RAISE EXCEPTION 'booking: biet danh khong duoc chua so dien thoai'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'bookings_nickname_no_phone';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER bookings_nickname_no_phone BEFORE INSERT OR UPDATE OF guest_nickname ON bookings
  FOR EACH ROW EXECUTE FUNCTION bookings_check_nickname();

-- Booking: held -> confirmed | cancelled | expired; confirmed -> cancelled.
CREATE FUNCTION bookings_check_transition() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NOT (
    (OLD.status = 'held' AND NEW.status IN ('confirmed', 'cancelled', 'expired'))
    OR (OLD.status = 'confirmed' AND NEW.status = 'cancelled')
  ) THEN
    RAISE EXCEPTION 'booking: khong the chuyen % -> %', OLD.status, NEW.status
      USING ERRCODE = 'check_violation', CONSTRAINT = 'bookings_status_transition';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER bookings_status_transition BEFORE UPDATE OF status ON bookings
  FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION bookings_check_transition();

-- Huỷ hoặc hết hạn giữ chỗ thì nhả mọi phòng trong cùng transaction.
CREATE FUNCTION bookings_release_rooms() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM booking_rooms
    WHERE booking_id = NEW.id AND status IN ('checked_in', 'checked_out')
  ) THEN
    RAISE EXCEPTION 'booking: khach da nhan phong, khong the huy'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'bookings_cancel_after_check_in';
  END IF;
  UPDATE booking_rooms SET status = 'cancelled'
  WHERE booking_id = NEW.id AND status = 'reserved';
  RETURN NULL;
END $$;

CREATE TRIGGER bookings_release_rooms AFTER UPDATE OF status ON bookings
  FOR EACH ROW
  WHEN (OLD.status IS DISTINCT FROM NEW.status AND NEW.status IN ('cancelled', 'expired'))
  EXECUTE FUNCTION bookings_release_rooms();

-- Lượt ở: reserved -> checked_in -> checked_out; reserved -> cancelled | no_show;
-- no_show -> checked_in (khách đến muộn, chỉ được khi phòng còn trống).
CREATE FUNCTION booking_rooms_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  booking_status text;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.booking_id <> OLD.booking_id THEN
    RAISE EXCEPTION 'luot o: khong duoc chuyen sang booking khac'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'booking_rooms_fixed_booking';
  END IF;

  -- Đổi thẳng room_id sẽ xoá dấu vết phòng cũ. Chuyển phòng là mở lượt mới.
  IF TG_OP = 'UPDATE' AND OLD.status IN ('checked_in', 'checked_out')
    AND NEW.room_id IS DISTINCT FROM OLD.room_id THEN
    RAISE EXCEPTION 'luot o: khach da nhan phong, hay dung chuyen phong'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'booking_rooms_fixed_room';
  END IF;

  IF TG_OP = 'INSERT' AND NEW.status <> 'reserved' THEN
    RAISE EXCEPTION 'luot o: phai bat dau tu reserved, khong phai %', NEW.status
      USING ERRCODE = 'check_violation', CONSTRAINT = 'booking_rooms_status_transition';
  END IF;

  IF TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT (
    (OLD.status = 'reserved' AND NEW.status IN ('checked_in', 'cancelled', 'no_show'))
    OR (OLD.status = 'no_show' AND NEW.status = 'checked_in')
    OR (OLD.status = 'checked_in' AND NEW.status = 'checked_out')
  ) THEN
    RAISE EXCEPTION 'luot o: khong the chuyen % -> %', OLD.status, NEW.status
      USING ERRCODE = 'check_violation', CONSTRAINT = 'booking_rooms_status_transition';
  END IF;

  -- Khoá dòng booking để không nhận phòng hay thêm phòng đúng lúc booking đang bị huỷ.
  IF TG_OP = 'INSERT' OR (NEW.status <> OLD.status AND NEW.status = 'checked_in') THEN
    SELECT status INTO booking_status FROM bookings WHERE id = NEW.booking_id FOR SHARE;
    IF booking_status IN ('cancelled', 'expired')
      OR (NEW.status = 'checked_in' AND booking_status <> 'confirmed') THEN
      RAISE EXCEPTION 'luot o: booking dang o trang thai %', booking_status
        USING ERRCODE = 'check_violation', CONSTRAINT = 'booking_rooms_booking_active';
    END IF;
  END IF;

  IF NEW.cleaning_minutes IS NULL THEN
    SELECT cleaning_minutes INTO NEW.cleaning_minutes FROM hotels WHERE id = NEW.hotel_id;
  END IF;

  -- Đã nhận phòng thì tính từ giờ đến thật, dù sớm hay muộn. Ra sớm: nhả phòng sớm.
  -- Ra muộn: không kéo dài khoảng chiếm, để việc trả phòng luôn ghi nhận được.
  -- Muốn ở thêm thì dời ends_at; khi đó ràng buộc chống trùng sẽ kiểm tra lại.
  IF NEW.ends_at > NEW.starts_at THEN
    NEW.occupied := tstzrange(
      COALESCE(NEW.checked_in_at, NEW.starts_at),
      GREATEST(
        COALESCE(NEW.checked_in_at, NEW.starts_at),
        LEAST(NEW.ends_at, NEW.checked_out_at)
      ) + make_interval(mins => NEW.cleaning_minutes),
      '[)'
    );
  ELSE
    NEW.occupied := 'empty'; -- CHECK (ends_at > starts_at) sẽ báo lỗi rõ ràng
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER booking_rooms_guard BEFORE INSERT OR UPDATE ON booking_rooms
  FOR EACH ROW EXECUTE FUNCTION booking_rooms_guard();

-- Down Migration

DROP TABLE booking_rooms;
DROP TABLE bookings;
DROP TABLE channels;
DROP TABLE rooms;
DROP TABLE room_types;
DROP TABLE hotels;
DROP FUNCTION booking_rooms_guard();
DROP FUNCTION bookings_release_rooms();
DROP FUNCTION bookings_check_transition();
DROP FUNCTION bookings_check_nickname();
DROP FUNCTION set_updated_at();
