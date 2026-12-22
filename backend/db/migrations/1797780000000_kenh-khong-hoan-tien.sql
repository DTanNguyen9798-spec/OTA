-- Up Migration

-- Kênh mà khách sạn cho đánh dấu đơn "không hoàn tiền" (câu 52, chủ dự án chốt 22/12/2026):
-- Chủ bật từng kênh ở màn Cài đặt; có dòng = đang bật. Mặc định chưa bật kênh nào.
CREATE TABLE hotel_non_refundable_channels (
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  channel_code text NOT NULL REFERENCES channels (code)
    -- App Khách hoàn cọc theo quy tắc riêng; khách tại quầy đã nhận phòng.
    CONSTRAINT hotel_non_refundable_channels_allowed
    CHECK (channel_code NOT IN ('direct', 'walk_in')),
  PRIMARY KEY (hotel_id, channel_code)
);

-- Khách sạn đang dùng thì không bị gián đoạn: bật sẵn kênh đã có đơn được đánh dấu.
INSERT INTO hotel_non_refundable_channels (hotel_id, channel_code)
SELECT DISTINCT hotel_id, channel_code FROM bookings
WHERE non_refundable AND channel_code NOT IN ('direct', 'walk_in');

-- Down Migration

DROP TABLE hotel_non_refundable_channels;
