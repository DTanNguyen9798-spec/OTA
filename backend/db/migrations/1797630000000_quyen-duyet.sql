-- Up Migration

-- ---------------------------------------------------------------------------
-- Quyền duyệt Chủ cấp riêng cho từng nhân viên (chốt 15/12/2026, "admin = Chủ",
-- docs/nghiep-vu-khach-san.md mục 11). Chủ luôn có mọi quyền duyệt nên không có dòng ở
-- đây; người khác mặc định không có dòng nào, tức là không có quyền.
--   approve_payments          duyệt chuyển khoản (lệch tiền, chưa thấy tiền...), mục 3
--   approve_channel_bookings  duyệt tay booking từ kênh về, mục 2
-- Có dòng là có quyền. Thu quyền là xoá dòng; lịch sử cấp/thu nằm trong audit_log.
-- Quyền đọc lại từ database ở mỗi request nên thu quyền có hiệu lực ngay.
-- ---------------------------------------------------------------------------
CREATE TABLE staff_permissions (
  staff_id uuid NOT NULL,
  hotel_id uuid NOT NULL,
  permission text NOT NULL
    CHECK (permission IN ('approve_payments', 'approve_channel_bookings')),
  granted_by uuid,
  granted_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (staff_id, permission),
  -- Người được cấp và người cấp phải cùng khách sạn.
  FOREIGN KEY (staff_id, hotel_id) REFERENCES staff (id, hotel_id) ON DELETE CASCADE,
  FOREIGN KEY (granted_by, hotel_id) REFERENCES staff (id, hotel_id)
);

-- Chủ đã có mọi quyền duyệt: không cấp thêm cho Chủ, để màn phân quyền không hiện
-- quyền "thừa" và đổi vai trò khỏi Chủ không vô tình giữ lại quyền duyệt.
CREATE FUNCTION staff_permissions_not_owner() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM staff WHERE id = NEW.staff_id AND role = 'owner') THEN
    RAISE EXCEPTION 'chu da co moi quyen duyet'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'staff_permissions_not_owner';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER staff_permissions_not_owner
  BEFORE INSERT OR UPDATE ON staff_permissions
  FOR EACH ROW EXECUTE FUNCTION staff_permissions_not_owner();

-- Down Migration

DROP TRIGGER staff_permissions_not_owner ON staff_permissions;
DROP FUNCTION staff_permissions_not_owner();
DROP TABLE staff_permissions;
