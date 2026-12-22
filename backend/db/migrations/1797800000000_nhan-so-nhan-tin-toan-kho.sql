-- Up Migration

-- Nhãn số nhận tin cùng lỗ hổng với biệt danh (1797790000000): chữ số toàn khổ (０９０...) không
-- khớp [0-9]. Đưa về NFKC rồi mới kiểm; chỉ để kiểm, không sửa giá trị lưu.
-- Chỉ kiểm khi thêm dòng hoặc đổi nhãn: dòng cũ lỡ có nhãn xấu vẫn phải xoá được và xoay khoá được.
CREATE OR REPLACE FUNCTION alert_contacts_check() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF (TG_OP = 'INSERT' OR NEW.label IS DISTINCT FROM OLD.label)
     AND length(regexp_replace(normalize(NEW.label, NFKC), '[^0-9]', '', 'g')) >= 9 THEN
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

-- Down Migration

CREATE OR REPLACE FUNCTION alert_contacts_check() RETURNS trigger LANGUAGE plpgsql AS $$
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
