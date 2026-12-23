-- Up Migration

-- ---------------------------------------------------------------------------
-- Câu 76 (docs/nghiep-vu-khach-san.md mục 11): đếm sai mật khẩu theo từng cặp tài khoản và
-- địa chỉ mạng, để người ngoài gõ sai không khoá được tài khoản ở máy quầy. Mỗi tài khoản
-- còn một bộ đếm chung (`source` = 'account') với ngưỡng cao hơn, chặn dò từ nhiều địa chỉ.
-- `source` khác là bản băm của địa chỉ, để không hiện IP khi xem bảng (băm không khoá bí
-- mật, người có cả database vẫn dò lại được).
-- Thay cho staff.failed_attempts và staff.locked_until. Hai cột đó giữ lại, không dùng nữa,
-- để máy chủ bản cũ vẫn chạy giữa lúc migrate và khởi động lại.
-- ---------------------------------------------------------------------------
CREATE TABLE staff_login_counters (
  staff_id uuid NOT NULL REFERENCES staff (id) ON DELETE CASCADE,
  source text NOT NULL,
  failed_attempts integer NOT NULL CHECK (failed_attempts >= 0),
  window_start timestamptz NOT NULL,
  locked_until timestamptz,
  PRIMARY KEY (staff_id, source)
);

COMMENT ON COLUMN staff.failed_attempts IS 'Không dùng nữa, xem staff_login_counters.';
COMMENT ON COLUMN staff.locked_until IS 'Không dùng nữa, xem staff_login_counters.';

-- Trừ một lượt. NULL: đang khoá. true: lượt này chạm ngưỡng, sai là khoá.
CREATE FUNCTION staff_login_hit(p_staff uuid, p_source text, p_max integer, p_minutes integer)
RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE
  v_now timestamptz := clock_timestamp();
  v_span interval := make_interval(mins => p_minutes);
  v_last boolean;
BEGIN
  INSERT INTO staff_login_counters AS c (staff_id, source, failed_attempts, window_start)
  VALUES (p_staff, p_source, 1, v_now)
  ON CONFLICT (staff_id, source) DO UPDATE SET
    -- Hết khoá hoặc lượt đầu đã quá lâu: đếm lại từ đầu.
    failed_attempts = CASE WHEN c.locked_until IS NOT NULL OR c.window_start <= v_now - v_span
      THEN 1 ELSE c.failed_attempts + 1 END,
    window_start = CASE WHEN c.locked_until IS NOT NULL OR c.window_start <= v_now - v_span
      THEN v_now ELSE c.window_start END,
    locked_until = CASE WHEN c.locked_until IS NULL AND c.window_start > v_now - v_span
      AND c.failed_attempts + 1 >= p_max THEN v_now + v_span END
  WHERE c.locked_until IS NULL OR c.locked_until <= v_now
  RETURNING locked_until IS NOT NULL INTO v_last;
  RETURN v_last;
END $$;

-- Trừ lượt ở cả hai bộ đếm TRƯỚC khi so mật khẩu. Không trả dòng nào: tài khoản không hoạt
-- động hoặc đang tạm khoá. Thứ tự khoá: nhân viên, địa chỉ, tài khoản (như lúc đặt lại mật khẩu).
CREATE FUNCTION staff_login_try(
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

-- Mật khẩu đúng: xoá bộ đếm của địa chỉ này, trả lại lượt vừa trừ ở bộ đếm chung (không xoá,
-- để người đang dò từ nơi khác không được đếm lại từ đầu). Dọn luôn dòng cũ của tài khoản.
CREATE FUNCTION staff_login_ok(p_staff uuid, p_source text)
RETURNS void LANGUAGE sql AS $$
  DELETE FROM staff_login_counters
    WHERE staff_id = p_staff AND source <> 'account'
      AND (source = p_source OR window_start < now() - interval '1 day');
  UPDATE staff_login_counters SET
    failed_attempts = GREATEST(failed_attempts - 1, 0), locked_until = NULL
    WHERE staff_id = p_staff AND source = 'account';
$$;

-- Down Migration

DROP FUNCTION staff_login_ok(uuid, text);
DROP FUNCTION staff_login_try(uuid, text, integer, integer, integer);
DROP FUNCTION staff_login_hit(uuid, text, integer, integer);
COMMENT ON COLUMN staff.locked_until IS NULL;
COMMENT ON COLUMN staff.failed_attempts IS NULL;
DROP TABLE staff_login_counters;
