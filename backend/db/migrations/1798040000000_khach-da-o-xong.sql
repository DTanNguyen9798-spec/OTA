-- Up Migration

-- ---------------------------------------------------------------------------
-- "Khách đã ở xong" (câu 98: A, docs/nghiep-vu-khach-san.md mục 8): lượt đã xác nhận, giờ ra đã
-- qua mà quầy quên bấm nhận phòng thì Chủ, Quản lý chốt thẳng reserved -> checked_out, giờ vào/ra
-- lấy đúng theo đơn. Phải là MỘT lệnh UPDATE: đi qua checked_in sẽ vướng chỉ mục
-- booking_rooms_one_guest_in_room khi phòng đó đang có khách khác.
--
-- Chỉ mở đúng đường đó, mọi điều kiện kiểm ở đây chứ không chỉ trong code:
--   - giờ ra đã qua (đồng hồ PostgreSQL),
--   - giờ hẹn không đổi trong cùng lệnh, checked_in_at = starts_at, checked_out_at = ends_at,
--     nên khoảng chiếm phòng, kỳ đối soát (ngày của checked_out_at) đúng bằng của đơn,
--   - booking đang 'confirmed' (khoá FOR SHARE như khi nhận phòng).
-- Lượt 'no_show' không đi đường này (ngoài phạm vi câu 98). Chống trùng phòng, tồn phòng,
-- khoá kỳ, outbox vẫn do các trigger và ràng buộc sẵn có.
-- Chép nguyên hàm của 1797033600000, chỉ thêm hai điều kiện.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION booking_rooms_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  booking_status text;
  stayed_out boolean := false;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    stayed_out := OLD.status = 'reserved' AND NEW.status = 'checked_out';
  END IF;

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
    OR (stayed_out
      AND NEW.starts_at = OLD.starts_at AND NEW.ends_at = OLD.ends_at
      AND NEW.checked_in_at IS NOT DISTINCT FROM NEW.starts_at
      AND NEW.checked_out_at IS NOT DISTINCT FROM NEW.ends_at
      AND NEW.ends_at <= clock_timestamp())
  ) THEN
    RAISE EXCEPTION 'luot o: khong the chuyen % -> %', OLD.status, NEW.status
      USING ERRCODE = 'check_violation', CONSTRAINT = 'booking_rooms_status_transition';
  END IF;

  -- Khoá dòng booking để không nhận phòng hay thêm phòng đúng lúc booking đang bị huỷ.
  IF TG_OP = 'INSERT' OR (NEW.status <> OLD.status AND NEW.status = 'checked_in')
    OR stayed_out THEN
    SELECT status INTO booking_status FROM bookings WHERE id = NEW.booking_id FOR SHARE;
    IF booking_status IN ('cancelled', 'expired')
      OR (NEW.status IN ('checked_in', 'checked_out') AND booking_status <> 'confirmed') THEN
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

-- Down Migration

-- Trả hàm về bản 1797033600000. Lượt đã chốt theo đường này giữ nguyên (checked_out hợp lệ);
-- chỉ là không chốt thêm được nữa. Chạy code cũ sau khi rollback thì nút báo lỗi 409.
CREATE OR REPLACE FUNCTION booking_rooms_guard() RETURNS trigger LANGUAGE plpgsql AS $$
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
