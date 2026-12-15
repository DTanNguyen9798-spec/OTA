-- Up Migration

-- ---------------------------------------------------------------------------
-- Quản trị kênh bán (kênh đầu mối) từ web quản trị hệ thống, thay cho sửa thẳng
-- database. Chủ dự án: "phải cho bổ sung kênh về sau" (docs/nghiep-vu-khach-san.md mục 2).
-- Không xoá kênh: booking, điều khoản kênh và nhật ký còn trỏ tới. Thôi dùng thì tắt.
-- ---------------------------------------------------------------------------
ALTER TABLE channels
  ADD COLUMN is_active boolean NOT NULL DEFAULT true,
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now(),
  -- Cùng giới hạn với `channelCode` của API giữ chỗ.
  ADD CONSTRAINT channels_code_length CHECK (char_length(code) <= 32),
  ADD CONSTRAINT channels_name_valid
    CHECK (btrim(name) <> '' AND char_length(name) <= 100);

-- Hai kênh trùng tên thì lễ tân chọn nhầm. Không phân biệt hoa thường.
CREATE UNIQUE INDEX channels_name_key ON channels (lower(name));

CREATE TRIGGER channels_updated_at BEFORE UPDATE ON channels
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Mã kênh nằm trong booking, điều khoản kênh, nhật ký và cả trong code (`direct`,
-- `walk_in`, view đối soát): không cho đổi. `has_external_code` quyết định booking cũ có
-- nhận mã đơn hay không: chỉ đặt lúc tạo. Kênh app Khách và tại quầy luôn phải bật.
CREATE FUNCTION channels_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'khong xoa kenh, hay tat kenh'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'channels_no_delete';
  END IF;
  IF NEW.code IS DISTINCT FROM OLD.code THEN
    RAISE EXCEPTION 'ma kenh khong doi duoc'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'channels_code_immutable';
  END IF;
  IF NEW.has_external_code IS DISTINCT FROM OLD.has_external_code THEN
    RAISE EXCEPTION 'kenh co ma don hay khong chi dat luc tao'
      USING ERRCODE = 'check_violation',
        CONSTRAINT = 'channels_external_code_immutable';
  END IF;
  IF NOT NEW.is_active AND NEW.code IN ('direct', 'walk_in') THEN
    RAISE EXCEPTION 'kenh he thong luon bat'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'channels_system_active';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER channels_guard BEFORE UPDATE OR DELETE ON channels
  FOR EACH ROW EXECUTE FUNCTION channels_guard();

-- Kênh đã tắt không nhận booking mới. Booking đã có vẫn xác nhận, nhận phòng, trả phòng,
-- huỷ và đối soát bình thường.
-- FOR SHARE: tắt kênh (UPDATE) chờ booking đang tạo xong và ngược lại, không lọt đơn.
CREATE FUNCTION bookings_channel_active() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  active boolean;
BEGIN
  SELECT is_active INTO active FROM channels WHERE code = NEW.channel_code FOR SHARE;
  -- Không có kênh thì khoá ngoại báo lỗi.
  IF active IS FALSE THEN
    RAISE EXCEPTION 'kenh da tat'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'bookings_channel_active';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER bookings_channel_active
  BEFORE INSERT OR UPDATE OF channel_code ON bookings
  FOR EACH ROW EXECUTE FUNCTION bookings_channel_active();

-- Down Migration

DROP TRIGGER bookings_channel_active ON bookings;
DROP FUNCTION bookings_channel_active();
DROP TRIGGER channels_guard ON channels;
DROP FUNCTION channels_guard();
DROP TRIGGER channels_updated_at ON channels;
DROP INDEX channels_name_key;
ALTER TABLE channels
  DROP CONSTRAINT channels_name_valid,
  DROP CONSTRAINT channels_code_length,
  DROP COLUMN updated_at,
  DROP COLUMN created_at,
  DROP COLUMN is_active;
