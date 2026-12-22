-- Up Migration

-- Chữ số toàn khổ (０９０...) và các dạng chữ số tương thích khác không khớp [0-9] nên lọt qua
-- trigger chặn số điện thoại. Đưa về NFKC rồi mới kiểm; chỉ để kiểm, không sửa giá trị lưu.
CREATE OR REPLACE FUNCTION bookings_check_nickname() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF length(regexp_replace(normalize(NEW.guest_nickname, NFKC), '[^0-9]', '', 'g')) >= 9 THEN
    RAISE EXCEPTION 'booking: biet danh khong duoc chua so dien thoai'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'bookings_nickname_no_phone';
  END IF;
  RETURN NEW;
END $$;

-- Họ tên có trigger riêng và cùng lỗ hổng. Giữ nguyên luật dấu ngăn cũ, chỉ thêm NFKC.
CREATE OR REPLACE FUNCTION bookings_check_full_name() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF normalize(NEW.guest_full_name, NFKC) ~ '([0-9][ .-]?){9,}' THEN
    RAISE EXCEPTION 'booking: ho ten khong duoc chua so dien thoai'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'bookings_full_name_no_phone';
  END IF;
  RETURN NEW;
END $$;

-- Down Migration

CREATE OR REPLACE FUNCTION bookings_check_full_name() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.guest_full_name ~ '([0-9][ .-]?){9,}' THEN
    RAISE EXCEPTION 'booking: ho ten khong duoc chua so dien thoai'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'bookings_full_name_no_phone';
  END IF;
  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION bookings_check_nickname() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF length(regexp_replace(NEW.guest_nickname, '[^0-9]', '', 'g')) >= 9 THEN
    RAISE EXCEPTION 'booking: biet danh khong duoc chua so dien thoai'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'bookings_nickname_no_phone';
  END IF;
  RETURN NEW;
END $$;
