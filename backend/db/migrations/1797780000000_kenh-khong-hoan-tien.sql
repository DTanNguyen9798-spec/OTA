-- Up Migration

-- ---------------------------------------------------------------------------
-- Chủ khách sạn chọn kênh nào được đánh dấu đơn "không hoàn tiền" (chủ dự án chốt, câu 52,
-- docs/nghiep-vu-khach-san.md mục 8). Chỉ lưu kênh Chủ đã chỉnh. KHÔNG có dòng = được đánh
-- dấu, như trước migration này, kể cả kênh thêm về sau. `direct` (app Khách) và `walk_in`
-- (tại quầy) không bao giờ được.
-- ---------------------------------------------------------------------------
CREATE TABLE hotel_non_refundable_channels (
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  channel_code text NOT NULL REFERENCES channels (code)
    CONSTRAINT hotel_non_refundable_channels_not_system
    CHECK (channel_code NOT IN ('direct', 'walk_in')),
  enabled boolean NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (hotel_id, channel_code)
);

CREATE TRIGGER hotel_non_refundable_channels_updated_at
  BEFORE UPDATE ON hotel_non_refundable_channels
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Quy tắc nằm một chỗ: trigger dưới, `GET /channels` và màn cài đặt cùng dùng.
CREATE FUNCTION non_refundable_allowed(p_hotel uuid, p_channel text) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT p_channel NOT IN ('direct', 'walk_in') AND COALESCE(
    (SELECT s.enabled FROM hotel_non_refundable_channels s
     WHERE s.hotel_id = p_hotel AND s.channel_code = p_channel), true)
$$;

-- Chặn mọi đường ghi cờ (tạo đơn hay đánh dấu sau). Chỉ xét lúc cờ chuyển sang bật: đơn đã
-- đánh dấu trước khi Chủ tắt kênh vẫn giữ cờ, vẫn đổi trạng thái và bỏ đánh dấu được.
-- Khoá chung với lúc Chủ đổi cài đặt (NonRefundableChannelsService.update khoá riêng cùng
-- khoá): tắt kênh xong thì không còn lượt đánh dấu dở nào lọt qua. Dùng khoá tư vấn vì
-- kênh chưa chỉnh thì chưa có dòng để khoá.
CREATE FUNCTION bookings_non_refundable_channel() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_advisory_xact_lock_shared(hashtextextended(
    'non_refundable_channel:' || NEW.hotel_id || ':' || NEW.channel_code, 0));
  IF NOT non_refundable_allowed(NEW.hotel_id, NEW.channel_code) THEN
    RAISE EXCEPTION 'kenh khong ap dung khong hoan tien'
      USING ERRCODE = 'check_violation',
        CONSTRAINT = 'bookings_non_refundable_channel';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER bookings_non_refundable_channel_insert BEFORE INSERT ON bookings
  FOR EACH ROW WHEN (NEW.non_refundable)
  EXECUTE FUNCTION bookings_non_refundable_channel();
CREATE TRIGGER bookings_non_refundable_channel_update
  BEFORE UPDATE OF non_refundable ON bookings
  FOR EACH ROW WHEN (NEW.non_refundable AND NOT OLD.non_refundable)
  EXECUTE FUNCTION bookings_non_refundable_channel();

-- Down Migration

DROP TRIGGER bookings_non_refundable_channel_update ON bookings;
DROP TRIGGER bookings_non_refundable_channel_insert ON bookings;
DROP FUNCTION bookings_non_refundable_channel();
DROP FUNCTION non_refundable_allowed(uuid, text);
DROP TABLE hotel_non_refundable_channels;
