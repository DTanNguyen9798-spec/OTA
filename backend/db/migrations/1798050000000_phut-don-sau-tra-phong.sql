-- Up Migration

-- ---------------------------------------------------------------------------
-- Câu 101 (A) và 103 (A), docs/nghiep-vu-khach-san.md mục 8 "Dọn phòng".
--
-- 103: khách trả muộn hơn giờ hẹn thì phút dọn tính từ lúc bấm trả thật, không từ giờ ra hẹn.
-- Cờ booking_rooms.clean_after_checkout: code bật cờ ngay trong lệnh trả phòng, trong một
-- SAVEPOINT. Khoảng chiếm phòng dài ra mà vướng lượt kế tiếp (booking_rooms_no_overlap) hay hết
-- hạng (room_availability_capacity) thì code quay lại SAVEPOINT và trả phòng như cũ (cờ tắt,
-- phút dọn tính từ giờ ra hẹn), rồi báo quầy dọn gấp. Nên việc trả phòng không bao giờ hỏng vì
-- cờ này. Trả sớm: như cũ (đã tính từ lúc trả thật). Lượt "Khách đã ở xong" (câu 98,
-- 1798040000000) có checked_out_at = ends_at nên cờ không đổi gì.
-- Kỳ đối soát, báo cáo vẫn theo checked_out_at, không theo khoảng chiếm phòng.
--
-- 101: bảng room_cleaning nhắc "Chưa dọn". Chỉ để nhắc: không đụng occupied, room_availability
-- hay ràng buộc chống trùng, nên phòng chưa bấm "Đã dọn xong" vẫn bán, xếp, nhận khách được.
-- Trigger ghi khi lượt chuyển checked_in -> checked_out (trả phòng, chuyển phòng), không ghi
-- cho "Khách đã ở xong" (lượt đã qua, quầy chốt lại sổ). Bảng bắt đầu rỗng: dữ liệu cũ không
-- hiện "Chưa dọn". Không ghi outbox (không phải đổi trạng thái booking).
-- ---------------------------------------------------------------------------

ALTER TABLE booking_rooms ADD COLUMN clean_after_checkout boolean NOT NULL DEFAULT false;

-- Mỗi phòng một dòng: lượt trả gần nhất của phòng. Chưa dọn = cleaned_at IS NULL.
CREATE TABLE room_cleaning (
  room_id uuid PRIMARY KEY,
  hotel_id uuid NOT NULL,
  booking_room_id uuid NOT NULL REFERENCES booking_rooms (id),
  -- Lúc khách trả thật (checked_out_at của lượt đó).
  vacated_at timestamptz NOT NULL,
  cleaned_at timestamptz,
  cleaned_by uuid REFERENCES staff (id),
  FOREIGN KEY (room_id, hotel_id) REFERENCES rooms (id, hotel_id),
  CONSTRAINT room_cleaning_cleaned_fields CHECK ((cleaned_at IS NULL) = (cleaned_by IS NULL))
);
CREATE INDEX room_cleaning_hotel_idx ON room_cleaning (hotel_id);

-- Lượt trả sau thay lượt trước và mở lại "Chưa dọn". Không lùi về lượt cũ hơn.
CREATE FUNCTION booking_rooms_mark_unclean() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO room_cleaning (room_id, hotel_id, booking_room_id, vacated_at)
  VALUES (NEW.room_id, NEW.hotel_id, NEW.id, NEW.checked_out_at)
  ON CONFLICT (room_id) DO UPDATE
    SET booking_room_id = EXCLUDED.booking_room_id, vacated_at = EXCLUDED.vacated_at,
      cleaned_at = NULL, cleaned_by = NULL
    WHERE room_cleaning.vacated_at <= EXCLUDED.vacated_at;
  RETURN NULL;
END $$;

CREATE TRIGGER booking_rooms_room_cleaning AFTER UPDATE OF status ON booking_rooms
  FOR EACH ROW WHEN (OLD.status = 'checked_in' AND NEW.status = 'checked_out')
  EXECUTE FUNCTION booking_rooms_mark_unclean();

-- Chép nguyên hàm của 1798040000000, thêm: cờ clean_after_checkout chỉ bật được đúng lúc trả
-- phòng (checked_in -> checked_out), không tắt được sau đó; bật thì hết khoảng chiếm phòng là
-- lúc trả thật cộng phút dọn.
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

  IF (TG_OP = 'INSERT' AND NEW.clean_after_checkout)
    OR (TG_OP = 'UPDATE' AND NEW.clean_after_checkout IS DISTINCT FROM OLD.clean_after_checkout
      AND NOT (NEW.clean_after_checkout
        AND OLD.status = 'checked_in' AND NEW.status = 'checked_out')) THEN
    RAISE EXCEPTION 'luot o: chi bat phut don sau tra phong luc tra phong'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'booking_rooms_clean_after_checkout';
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
  -- Ra muộn: mặc định không kéo dài khoảng chiếm, để việc trả phòng luôn ghi nhận được; có cờ
  -- clean_after_checkout (code đã thử trong SAVEPOINT) thì phút dọn tính từ lúc trả thật.
  -- Muốn ở thêm thì dời ends_at; khi đó ràng buộc chống trùng sẽ kiểm tra lại.
  IF NEW.ends_at > NEW.starts_at THEN
    NEW.occupied := tstzrange(
      COALESCE(NEW.checked_in_at, NEW.starts_at),
      GREATEST(
        COALESCE(NEW.checked_in_at, NEW.starts_at),
        CASE WHEN NEW.clean_after_checkout AND NEW.checked_out_at IS NOT NULL
          THEN NEW.checked_out_at
          ELSE LEAST(NEW.ends_at, NEW.checked_out_at)
        END
      ) + make_interval(mins => NEW.cleaning_minutes),
      '[)'
    );
  ELSE
    NEW.occupied := 'empty'; -- CHECK (ends_at > starts_at) sẽ báo lỗi rõ ràng
  END IF;
  RETURN NEW;
END $$;

-- Down Migration

-- Trả hàm về bản 1798040000000. Lượt đã trả muộn có khoảng chiếm dài tới lúc trả thật + phút dọn
-- vẫn giữ khoảng đó (và tồn phòng tương ứng) cho tới khi dòng được sửa lần sau: khi đó trigger
-- cũ tính lại theo giờ ra hẹn, chỉ co lại nên không vướng chống trùng hay hết hạng.
-- Bảng nhắc "Chưa dọn" bị xoá: chỉ là lời nhắc, lịch sử bấm nằm trong audit_log.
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

DROP TRIGGER booking_rooms_room_cleaning ON booking_rooms;
DROP FUNCTION booking_rooms_mark_unclean();
DROP TABLE room_cleaning;
ALTER TABLE booking_rooms DROP COLUMN clean_after_checkout;
