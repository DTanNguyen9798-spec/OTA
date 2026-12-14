-- Up Migration

-- Số nhận tin nhắn dự phòng của khách sạn (đơn chưa ai nhận sau 60 giây).
-- RIÊNG TƯ: số điện thoại chỉ lưu dạng mã hoá cấp trường (AES-256-GCM, khoá ngoài database);
-- database chỉ biết 3 số cuối để hiển thị. Xoá là xoá luôn bản mã, giữ dòng để đối chiếu chi phí
-- tin đã gửi. Giới hạn số dòng đang dùng mỗi khách sạn do code kiểm tra khi khoá dòng hotels.
CREATE TABLE alert_contacts (
  id uuid PRIMARY KEY,
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  label text NOT NULL CHECK (btrim(label) <> '' AND char_length(label) <= 50),
  -- v<phiên bản khoá>.<base64url>. NULL khi đã xoá.
  phone_encrypted text CHECK (phone_encrypted ~ '^v[0-9]{1,5}\.[A-Za-z0-9_-]+$'),
  phone_last3 text NOT NULL CHECK (phone_last3 ~ '^[0-9]{3}$'),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid NOT NULL,
  removed_at timestamptz,
  removed_by uuid,
  UNIQUE (id, hotel_id),
  FOREIGN KEY (created_by, hotel_id) REFERENCES staff (id, hotel_id),
  FOREIGN KEY (removed_by, hotel_id) REFERENCES staff (id, hotel_id),
  CONSTRAINT alert_contacts_removed_fields CHECK (
    is_active = (phone_encrypted IS NOT NULL)
    AND is_active = (removed_at IS NULL)
    AND is_active = (removed_by IS NULL)
  )
);
COMMENT ON COLUMN alert_contacts.label IS 'Không ghi số điện thoại vào nhãn.';
CREATE INDEX alert_contacts_active_idx ON alert_contacts (hotel_id) WHERE is_active;

-- Nhãn hiện trong nhật ký và trên app: chặn lỡ tay gõ số điện thoại vào (cùng luật với biệt danh).
CREATE FUNCTION alert_contacts_check() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF length(regexp_replace(NEW.label, '[^0-9]', '', 'g')) >= 9 THEN
    RAISE EXCEPTION 'so nhan tin: nhan khong duoc chua so dien thoai'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'alert_contacts_label_no_phone';
  END IF;
  -- Đã xoá thì không dùng lại: muốn dùng lại số đó thì thêm dòng mới.
  IF TG_OP = 'UPDATE' AND NOT OLD.is_active AND NEW.is_active THEN
    RAISE EXCEPTION 'so nhan tin: da xoa thi khong bat lai'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'alert_contacts_no_reactivate';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER alert_contacts_check BEFORE INSERT OR UPDATE ON alert_contacts
  FOR EACH ROW EXECUTE FUNCTION alert_contacts_check();

-- Down Migration

DROP TABLE alert_contacts;
DROP FUNCTION alert_contacts_check();
