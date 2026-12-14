-- Up Migration

-- Đếm chữ số thay vì dò theo dấu ngăn: 0900/000/000, 0900_000_000, +84 (90) ... đều bị chặn.
-- Số điện thoại Việt Nam có ít nhất 9 chữ số, kể cả khi bỏ số 0 đầu. Năm sinh, ngày sinh vẫn được.
CREATE OR REPLACE FUNCTION bookings_check_nickname() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF length(regexp_replace(NEW.guest_nickname, '[^0-9]', '', 'g')) >= 9 THEN
    RAISE EXCEPTION 'booking: biet danh khong duoc chua so dien thoai'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'bookings_nickname_no_phone';
  END IF;
  RETURN NEW;
END $$;

-- Down Migration

CREATE OR REPLACE FUNCTION bookings_check_nickname() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.guest_nickname ~ '([0-9][ .-]?){9,}' THEN
    RAISE EXCEPTION 'booking: biet danh khong duoc chua so dien thoai'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'bookings_nickname_no_phone';
  END IF;
  RETURN NEW;
END $$;
