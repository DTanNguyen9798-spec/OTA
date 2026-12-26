-- Up Migration

-- Chỉ làm nhanh, không đổi kết quả: các câu dưới đây chậm dần theo số đơn cũ.

-- Lượt đang chiếm một block của khách sạn: số mở bán (sale_cap_left). Trước đây mỗi block đọc mọi
-- đơn app cũ của khách sạn, vài chục nghìn đơn thì tra phòng vượt hạn 4 giây.
CREATE INDEX booking_rooms_hotel_occupied_idx ON booking_rooms USING gist (hotel_id, occupied)
  WHERE counted_as IS NOT NULL;

-- Trigger tồn phòng xoá dòng hết lượt của một phòng: khỏi đọc mọi block cũ của phòng đó.
CREATE INDEX room_block_usage_empty_idx ON room_block_usage (room_id) WHERE stays = 0;

-- Chép nguyên hàm của 1797750000000, chỉ lọc khách sạn ở lượt ở thay vì ở đơn để dùng chỉ mục
-- trên (khoá ngoại bắt hai bên cùng khách sạn).
CREATE OR REPLACE FUNCTION sale_cap_left(p_type uuid, p_block timestamptz)
RETURNS integer LANGUAGE sql STABLE AS $$
  SELECT c.rooms
    - (
      SELECT count(*)::int
      FROM booking_rooms br
      JOIN bookings b ON b.id = br.booking_id
      LEFT JOIN rooms r ON r.id = br.room_id
      WHERE br.hotel_id = c.hotel_id AND b.device_hash IS NOT NULL
        AND b.created_at > c.created_at
        AND br.counted_as IS NOT NULL
        AND NOT (b.status = 'held' AND b.hold_expires_at <= now())
        AND COALESCE(r.room_type_id, br.room_type_id) = p_type
        AND br.occupied && tstzrange(p_block, p_block + interval '30 minutes')
    )
    - locked_free_rooms(p_type, p_block, c.created_at)
  FROM room_sale_caps c
  WHERE c.room_type_id = p_type
    AND c.period && tstzrange(p_block, p_block + interval '30 minutes')
  ORDER BY c.created_at DESC, c.id DESC
  LIMIT 1
$$;

-- Down Migration

CREATE OR REPLACE FUNCTION sale_cap_left(p_type uuid, p_block timestamptz)
RETURNS integer LANGUAGE sql STABLE AS $$
  SELECT c.rooms
    - (
      SELECT count(*)::int
      FROM booking_rooms br
      JOIN bookings b ON b.id = br.booking_id
      LEFT JOIN rooms r ON r.id = br.room_id
      WHERE b.hotel_id = c.hotel_id AND b.device_hash IS NOT NULL
        AND b.created_at > c.created_at
        AND br.counted_as IS NOT NULL
        AND NOT (b.status = 'held' AND b.hold_expires_at <= now())
        AND COALESCE(r.room_type_id, br.room_type_id) = p_type
        AND br.occupied && tstzrange(p_block, p_block + interval '30 minutes')
    )
    - locked_free_rooms(p_type, p_block, c.created_at)
  FROM room_sale_caps c
  WHERE c.room_type_id = p_type
    AND c.period && tstzrange(p_block, p_block + interval '30 minutes')
  ORDER BY c.created_at DESC, c.id DESC
  LIMIT 1
$$;

DROP INDEX room_block_usage_empty_idx;
DROP INDEX booking_rooms_hotel_occupied_idx;
