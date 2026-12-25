-- Up Migration

-- Mô tả và tiện ích của hạng phòng, chủ hoặc quản lý nhập, app Khách hiện cho khách. Chữ tự
-- do. Rỗng = chưa nhập. Giới hạn giống schema `updateRoomTypeSchema` của backend.
-- CHECK không nhận truy vấn con nên kiểm từng mục bằng hàm.
CREATE FUNCTION room_amenities_valid(items text[]) RETURNS boolean
  LANGUAGE sql IMMUTABLE AS $$
  SELECT cardinality(items) <= 20
    AND COALESCE(array_ndims(items), 1) = 1
    AND NOT EXISTS (
      SELECT 1 FROM unnest(items) AS i
      WHERE i IS NULL OR char_length(btrim(i)) = 0 OR char_length(i) > 40)
$$;

ALTER TABLE room_types
  ADD COLUMN description text NOT NULL DEFAULT '',
  ADD COLUMN amenities text[] NOT NULL DEFAULT '{}',
  ADD CONSTRAINT room_types_description_length CHECK (char_length(description) <= 500),
  ADD CONSTRAINT room_types_amenities_valid CHECK (room_amenities_valid(amenities));

-- Down Migration

-- Mất mô tả và tiện ích đã nhập; hạng phòng giữ nguyên.
ALTER TABLE room_types
  DROP CONSTRAINT room_types_description_length,
  DROP CONSTRAINT room_types_amenities_valid,
  DROP COLUMN description,
  DROP COLUMN amenities;
DROP FUNCTION room_amenities_valid(text[]);
