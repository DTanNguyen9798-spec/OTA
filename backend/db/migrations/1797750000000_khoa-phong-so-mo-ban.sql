-- Up Migration

-- Khoá tạm từng phòng (docs/nghiep-vu-khach-san.md mục 8, "Khoá phòng và số phòng mở bán").
-- Chỉ chặn đơn MỚI của app Khách; quầy, kênh và đơn đã có không đổi, nên không đụng tới
-- room_availability.blocked (cột đó chặn mọi kênh). Có dòng = đang khoá, không có giờ kết
-- thúc; mở khoá là xoá dòng, lịch sử nằm trong audit_log.
CREATE TABLE room_locks (
  room_id uuid PRIMARY KEY,
  hotel_id uuid NOT NULL,
  -- clock_timestamp(): so với lúc nhập số mở bán, hai việc xếp hàng bằng khoá hạng phòng.
  locked_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  locked_by uuid REFERENCES staff (id),
  FOREIGN KEY (room_id, hotel_id) REFERENCES rooms (id, hotel_id)
);
CREATE INDEX room_locks_hotel_idx ON room_locks (hotel_id);

-- Số phòng mở bán cho app Khách theo hạng, trong mốc [đầu, cuối). Chỉ thêm, không sửa:
-- lần nhập mới hơn thắng ở phần mốc chồng nhau.
CREATE TABLE room_sale_caps (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  hotel_id uuid NOT NULL,
  room_type_id uuid NOT NULL,
  period tstzrange NOT NULL CHECK (
    NOT isempty(period) AND NOT lower_inf(period) AND NOT upper_inf(period)
    AND lower_inc(period) AND NOT upper_inc(period)
  ),
  rooms integer NOT NULL CHECK (rooms >= 0),
  -- Mốc "lúc nhập": đơn app và khoá phòng có sau mốc này mới trừ tiếp vào rooms.
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  created_by uuid REFERENCES staff (id),
  FOREIGN KEY (room_type_id, hotel_id) REFERENCES room_types (id, hotel_id)
);
CREATE INDEX room_sale_caps_type_period_idx ON room_sale_caps USING gist (room_type_id, period);

-- Phòng đang khoá, đang hoạt động của hạng mà không có lượt ở nào chiếm ở block này (phòng
-- đã có khách thì đã bị trừ qua tồn phòng, không trừ hai lần). since: chỉ đếm khoá đặt sau
-- mốc này; NULL = mọi khoá.
CREATE FUNCTION locked_free_rooms(p_type uuid, p_block timestamptz, p_since timestamptz)
RETURNS integer LANGUAGE sql STABLE AS $$
  SELECT count(*)::int
  FROM room_locks l JOIN rooms r ON r.id = l.room_id
  WHERE r.room_type_id = p_type AND r.is_active
    AND (p_since IS NULL OR l.locked_at > p_since)
    AND NOT EXISTS (
      SELECT 1 FROM room_block_usage u WHERE u.room_id = r.id AND u.block_start = p_block
    )
$$;

-- Số app Khách còn bán theo lần nhập số mở bán mới nhất có mốc chạm block này:
-- N - đơn app tạo sau lúc nhập đang chiếm block - phòng khoá sau lúc nhập.
-- NULL = block không thuộc mốc nào (dùng số mặc định). Chỗ giữ quá hạn chưa nhả không tính.
-- Tra phòng (app Khách) và giữ chỗ dùng chung hàm này để ra cùng một con số.
CREATE FUNCTION sale_cap_left(p_type uuid, p_block timestamptz)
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

-- Down Migration

DROP FUNCTION sale_cap_left(uuid, timestamptz);
DROP FUNCTION locked_free_rooms(uuid, timestamptz, timestamptz);
DROP TABLE room_sale_caps;
DROP TABLE room_locks;
