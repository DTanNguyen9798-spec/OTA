-- Up Migration

-- ---------------------------------------------------------------------------
-- Quản trị toàn hệ thống (chủ dự án, nhân viên nền tảng): tách hẳn khỏi `staff`, không
-- thuộc khách sạn nào. Không có mật khẩu: người vận hành cấp phiên bằng lệnh
-- `npm run platform:admin` trên máy chủ. Không tạo sẵn tài khoản nào ở đây.
-- Không xoá: nhật ký còn trỏ tới. Thôi quyền thì is_active = false.
-- ---------------------------------------------------------------------------
CREATE TABLE platform_admins (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL CHECK (code ~ '^[A-Z][A-Z0-9]{1,15}$')
    CONSTRAINT platform_admins_code_key UNIQUE,
  display_name text NOT NULL CHECK (btrim(display_name) <> ''),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TRIGGER platform_admins_updated_at BEFORE UPDATE ON platform_admins
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Phiên riêng, không dùng chung `staff_sessions`: token khách sạn không mở được route
-- quản trị hệ thống và ngược lại. Chỉ lưu SHA-256 của token.
CREATE TABLE platform_admin_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_id uuid NOT NULL REFERENCES platform_admins (id),
  token_hash bytea NOT NULL UNIQUE CHECK (octet_length(token_hash) = 32),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz
);
CREATE INDEX platform_admin_sessions_open_idx ON platform_admin_sessions (admin_id)
  WHERE revoked_at IS NULL;

-- ---------------------------------------------------------------------------
-- Nhật ký thao tác trên dữ liệu chung (khu vực, cấp quyền): chỉ thêm.
-- `audit_log` gắn với một khách sạn nên không dùng được cho việc này.
-- ---------------------------------------------------------------------------
CREATE TABLE platform_audit_log (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  -- NULL = lệnh chạy trên máy chủ.
  actor_id uuid REFERENCES platform_admins (id),
  action text NOT NULL CHECK (action ~ '^[a-z_]+\.[a-z_]+$'),
  target_type text,
  target_id text,
  details jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(details) = 'object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((target_type IS NULL) = (target_id IS NULL))
);
COMMENT ON COLUMN platform_audit_log.details IS
  'Không ghi token, tên, điện thoại hay giấy tờ khách.';

CREATE FUNCTION platform_audit_log_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'nhat ky he thong: chi duoc them, khong duoc sua hay xoa'
    USING ERRCODE = 'check_violation', CONSTRAINT = 'platform_audit_log_append_only';
END $$;

CREATE TRIGGER platform_audit_log_append_only
  BEFORE UPDATE OR DELETE OR TRUNCATE ON platform_audit_log
  FOR EACH STATEMENT EXECUTE FUNCTION platform_audit_log_append_only();

-- Down Migration

DROP TABLE platform_audit_log;
DROP FUNCTION platform_audit_log_append_only();
DROP TABLE platform_admin_sessions;
DROP TABLE platform_admins;
