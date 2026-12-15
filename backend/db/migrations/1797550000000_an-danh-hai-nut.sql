-- Up Migration

-- ---------------------------------------------------------------------------
-- Ẩn danh thông tin khách: hai nút bật/tắt độc lập (chốt 15/12/2026, phương án A).
--   - Nút của khách sạn: `hotels.guest_anonymous`, chủ hoặc quản lý đổi.
--   - Nút của quản trị app Khách: `platform_settings.guest_app_anonymous`, chỉ quản trị
--     toàn hệ thống đổi.
-- Đơn từ app Khách: khách sạn chỉ thấy đầy đủ khi CẢ HAI nút đều tắt. Đơn khác: theo nút
-- của khách sạn. Tài liệu không nói mặc định nên mặc định BẬT ẩn danh cho an toàn.
-- ---------------------------------------------------------------------------
ALTER TABLE hotels ADD COLUMN guest_anonymous boolean NOT NULL DEFAULT true;
COMMENT ON COLUMN hotels.guest_anonymous IS
  'true: quầy chỉ thấy mã đơn, mã check-in, biệt danh. Đơn từ app Khách còn phụ thuộc platform_settings.guest_app_anonymous.';

-- Cài đặt chung toàn hệ thống: đúng một dòng (id luôn là true).
CREATE TABLE platform_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  guest_app_anonymous boolean NOT NULL DEFAULT true,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TRIGGER platform_settings_updated_at BEFORE UPDATE ON platform_settings
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();
INSERT INTO platform_settings DEFAULT VALUES;

-- Down Migration

DROP TABLE platform_settings;
ALTER TABLE hotels DROP COLUMN guest_anonymous;
