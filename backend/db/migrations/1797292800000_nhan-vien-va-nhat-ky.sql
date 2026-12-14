-- Up Migration

-- Mã khách sạn gõ khi đăng nhập, phân biệt hai khách sạn cùng có nhân viên LT01.
-- NULL = chưa cấp mã, chưa ai đăng nhập được.
ALTER TABLE hotels ADD COLUMN code text
  CONSTRAINT hotels_code_format CHECK (code ~ '^[A-Z][A-Z0-9]{1,15}$')
  CONSTRAINT hotels_code_key UNIQUE;

-- ---------------------------------------------------------------------------
-- Nhân viên. Không xoá: nhật ký còn trỏ tới. Nghỉ việc thì is_active = false.
-- ---------------------------------------------------------------------------
CREATE TABLE staff (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  code text NOT NULL CHECK (code ~ '^[A-Z][A-Z0-9]{1,15}$'),
  display_name text NOT NULL CHECK (btrim(display_name) <> ''),
  role text NOT NULL CHECK (role IN ('owner', 'manager', 'receptionist', 'accountant')),
  password_hash text NOT NULL,
  -- Mật khẩu do người khác cấp chỉ dùng để đổi sang mật khẩu riêng.
  must_change_password boolean NOT NULL DEFAULT true,
  is_active boolean NOT NULL DEFAULT true,
  failed_attempts integer NOT NULL DEFAULT 0 CHECK (failed_attempts >= 0),
  locked_until timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT staff_hotel_code_key UNIQUE (hotel_id, code),
  UNIQUE (id, hotel_id)
);
CREATE TRIGGER staff_updated_at BEFORE UPDATE ON staff
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ---------------------------------------------------------------------------
-- Phiên đăng nhập. Chỉ lưu SHA-256 của token: lộ database không lộ phiên.
-- ---------------------------------------------------------------------------
CREATE TABLE staff_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_id uuid NOT NULL REFERENCES staff (id),
  token_hash bytea NOT NULL UNIQUE CHECK (octet_length(token_hash) = 32),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz
);
CREATE INDEX staff_sessions_open_idx ON staff_sessions (staff_id) WHERE revoked_at IS NULL;

-- ---------------------------------------------------------------------------
-- Nhật ký thao tác: chỉ thêm.
-- ---------------------------------------------------------------------------
CREATE TABLE audit_log (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  -- NULL = không phải nhân viên đã đăng nhập (đăng nhập sai, lệnh trên máy chủ).
  actor_id uuid,
  action text NOT NULL CHECK (action ~ '^[a-z_]+\.[a-z_]+$'),
  target_type text,
  target_id text,
  details jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(details) = 'object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  -- Người thao tác phải thuộc đúng khách sạn ghi trong nhật ký.
  FOREIGN KEY (actor_id, hotel_id) REFERENCES staff (id, hotel_id),
  CHECK ((target_type IS NULL) = (target_id IS NULL))
);
COMMENT ON COLUMN audit_log.details IS
  'Không ghi mật khẩu, token, tên, điện thoại hay giấy tờ khách.';
CREATE INDEX audit_log_hotel_idx ON audit_log (hotel_id, id DESC);

CREATE FUNCTION audit_log_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'nhat ky: chi duoc them, khong duoc sua hay xoa'
    USING ERRCODE = 'check_violation', CONSTRAINT = 'audit_log_append_only';
END $$;

CREATE TRIGGER audit_log_append_only BEFORE UPDATE OR DELETE OR TRUNCATE ON audit_log
  FOR EACH STATEMENT EXECUTE FUNCTION audit_log_append_only();

-- Down Migration

DROP TABLE audit_log;
DROP FUNCTION audit_log_append_only();
DROP TABLE staff_sessions;
DROP TABLE staff;
ALTER TABLE hotels DROP COLUMN code;
