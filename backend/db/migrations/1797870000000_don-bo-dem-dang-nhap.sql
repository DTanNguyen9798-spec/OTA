-- Up Migration

-- ---------------------------------------------------------------------------
-- Bộ đếm sai mật khẩu theo địa chỉ mạng (1797850000000) chỉ được dọn khi tài khoản đó đăng
-- nhập đúng. Tài khoản bỏ không bị dò từ nhiều địa chỉ thì dòng cũ tích mãi. Nay mỗi lượt gõ
-- dọn luôn dòng quá một ngày của tài khoản đó. Chỉ thêm câu DELETE, còn lại chép nguyên.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION staff_login_try(
  p_staff uuid, p_source text, p_max integer, p_account_max integer, p_minutes integer)
RETURNS TABLE (id uuid, hotel_id uuid, password_hash text, is_last boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  v_source boolean;
  v_account boolean;
BEGIN
  PERFORM 1 FROM staff s WHERE s.id = p_staff AND s.is_active FOR KEY SHARE;
  IF NOT FOUND THEN RETURN; END IF;
  -- Đang khoá chung thì thôi, không trừ lượt của địa chỉ này: hết khoá chung là vào được ngay.
  IF EXISTS (SELECT 1 FROM staff_login_counters c WHERE c.staff_id = p_staff
    AND c.source = 'account' AND c.locked_until > clock_timestamp()) THEN RETURN; END IF;
  v_source := staff_login_hit(p_staff, p_source, p_max, p_minutes);
  IF v_source IS NULL THEN RETURN; END IF;
  v_account := staff_login_hit(p_staff, 'account', p_account_max, p_minutes);
  IF v_account IS NULL THEN RETURN; END IF;
  -- SKIP LOCKED: lượt gõ khác đang giữ dòng của địa chỉ nó và chờ dòng 'account' của lượt này.
  DELETE FROM staff_login_counters d WHERE d.staff_id = p_staff AND d.source IN (
    SELECT c.source FROM staff_login_counters c
    WHERE c.staff_id = p_staff AND c.source <> 'account'
      AND c.window_start < clock_timestamp() - interval '1 day'
    FOR UPDATE SKIP LOCKED);
  RETURN QUERY SELECT s.id, s.hotel_id, s.password_hash, v_source OR v_account
    FROM staff s WHERE s.id = p_staff AND s.is_active;
END $$;

-- Down Migration

CREATE OR REPLACE FUNCTION staff_login_try(
  p_staff uuid, p_source text, p_max integer, p_account_max integer, p_minutes integer)
RETURNS TABLE (id uuid, hotel_id uuid, password_hash text, is_last boolean)
LANGUAGE plpgsql AS $$
#variable_conflict use_column
DECLARE
  v_source boolean;
  v_account boolean;
BEGIN
  PERFORM 1 FROM staff s WHERE s.id = p_staff AND s.is_active FOR KEY SHARE;
  IF NOT FOUND THEN RETURN; END IF;
  -- Đang khoá chung thì thôi, không trừ lượt của địa chỉ này: hết khoá chung là vào được ngay.
  IF EXISTS (SELECT 1 FROM staff_login_counters c WHERE c.staff_id = p_staff
    AND c.source = 'account' AND c.locked_until > clock_timestamp()) THEN RETURN; END IF;
  v_source := staff_login_hit(p_staff, p_source, p_max, p_minutes);
  IF v_source IS NULL THEN RETURN; END IF;
  v_account := staff_login_hit(p_staff, 'account', p_account_max, p_minutes);
  IF v_account IS NULL THEN RETURN; END IF;
  RETURN QUERY SELECT s.id, s.hotel_id, s.password_hash, v_source OR v_account
    FROM staff s WHERE s.id = p_staff AND s.is_active;
END $$;
