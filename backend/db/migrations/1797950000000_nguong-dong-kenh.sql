-- Up Migration

-- ---------------------------------------------------------------------------
-- Ngưỡng đóng kênh (chủ dự án chốt 24/12/2026): hạng phòng còn từ `threshold` phòng trở
-- xuống trong 24 giờ tới thì app Lễ tân nhắc đóng hạng đó trên kênh. Chỉ để nhắc, không
-- đụng tồn phòng. Không có dòng = không nhắc. Mỗi khách sạn một bộ riêng.
-- ---------------------------------------------------------------------------
CREATE TABLE hotel_channel_thresholds (
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  channel_code text NOT NULL REFERENCES channels (code)
    CONSTRAINT hotel_channel_thresholds_not_system
    CHECK (channel_code NOT IN ('direct', 'walk_in')),
  threshold integer NOT NULL
    CONSTRAINT hotel_channel_thresholds_range CHECK (threshold BETWEEN 0 AND 1000),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (hotel_id, channel_code)
);

CREATE TRIGGER hotel_channel_thresholds_updated_at
  BEFORE UPDATE ON hotel_channel_thresholds
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Down Migration

DROP TABLE hotel_channel_thresholds;
