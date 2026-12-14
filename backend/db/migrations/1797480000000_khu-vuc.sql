-- Up Migration

-- Khu vực để khách chọn bằng tay trên app (không dùng vị trí thật của khách).
-- Danh sách khu vực là dữ liệu vận hành, không tạo sẵn ở đây.
CREATE TABLE areas (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (btrim(name) <> '') CONSTRAINT areas_name_key UNIQUE,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TRIGGER areas_updated_at BEFORE UPDATE ON areas
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- NULL = chưa lên app Khách: không hiện khi tìm phòng.
ALTER TABLE hotels ADD COLUMN area_id uuid REFERENCES areas (id);
CREATE INDEX hotels_area_idx ON hotels (area_id) WHERE area_id IS NOT NULL;

-- Down Migration

DROP INDEX hotels_area_idx;
ALTER TABLE hotels DROP COLUMN area_id;
DROP TABLE areas;
