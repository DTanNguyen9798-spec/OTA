-- Up Migration

-- ---------------------------------------------------------------------------
-- Tên hạng phòng trong email của kênh -> hạng phòng của khách sạn
-- (docs/thiet-ke-nhan-don-email.md mục 4). Quản trị hệ thống khai. Tên chưa khai thì thư
-- vào "cần xem tay", không đoán hạng.
-- ---------------------------------------------------------------------------
CREATE TABLE channel_room_map (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  channel_code text NOT NULL REFERENCES channels (code),
  -- Đã chuẩn hoá NFC và gọn khoảng trắng. Bên đọc email phải chuẩn hoá y như vậy.
  external_name text NOT NULL,
  room_type_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  -- Khoá ngoại kép: không trỏ sang hạng phòng của khách sạn khác.
  CONSTRAINT channel_room_map_room_type_fkey
    FOREIGN KEY (room_type_id, hotel_id) REFERENCES room_types (id, hotel_id),
  CONSTRAINT channel_room_map_name_valid CHECK (
    external_name <> ''
    AND char_length(external_name) <= 200
    AND external_name IS NFC NORMALIZED
    AND external_name = btrim(regexp_replace(external_name, '\s+', ' ', 'g'))
  )
);

-- Một tên chỉ ra đúng một hạng phòng, không phân biệt hoa thường.
CREATE UNIQUE INDEX channel_room_map_name_key
  ON channel_room_map (hotel_id, channel_code, lower(external_name));
CREATE INDEX channel_room_map_room_type_idx ON channel_room_map (room_type_id);

CREATE TRIGGER channel_room_map_updated_at BEFORE UPDATE ON channel_room_map
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Down Migration

DROP TABLE channel_room_map;
