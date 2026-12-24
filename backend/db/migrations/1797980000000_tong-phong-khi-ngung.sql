-- Up Migration

-- ---------------------------------------------------------------------------
-- Tổng phòng của hạng khi ngừng phòng (sửa 1797206400000). Trước đây block đang chạy giữ tổng
-- cũ: ngừng phòng trống A trong lúc phòng B có khách thì vẫn bán được chỗ của A. Còn các block
-- sau thì trừ ngay cả phòng đang dọn, dù lượt cũ của nó vẫn nằm trong booked, nên từ chối oan.
--
-- Nay với mọi block từ block đang chạy:
--   total_rooms = phòng đang hoạt động của hạng + phòng đã thôi bán mà lượt cũ còn chiếm block
-- Hai hàm trigger chép nguyên bản cũ, chỉ đổi chỗ tính total_rooms.
-- ---------------------------------------------------------------------------

-- Tìm theo hạng và block; khoá chính của bảng bắt đầu bằng phòng nên không dùng được.
CREATE INDEX room_block_usage_type_block_idx ON room_block_usage (room_type_id, block_start);

-- Phòng còn được đếm là bận của hạng ở block này nhưng không còn là phòng đang bán của hạng
-- (đã ngừng, hoặc đã đổi sang hạng khác).
CREATE FUNCTION retired_busy_rooms(p_type uuid, p_block timestamptz)
RETURNS integer LANGUAGE sql STABLE AS $$
  SELECT count(*)::int
  FROM room_block_usage u JOIN rooms r ON r.id = u.room_id
  WHERE u.room_type_id = p_type AND u.block_start = p_block AND u.stays > 0
    AND NOT (r.is_active AND r.room_type_id = p_type)
$$;

CREATE OR REPLACE FUNCTION booking_rooms_apply_inventory() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  -- Phần chiếm trước và sau thay đổi. Khoảng rỗng = không chiếm gì.
  old_period tstzrange := 'empty';
  new_period tstzrange := 'empty';
  old_room uuid;
  new_room uuid;
  old_type uuid;
  new_type uuid;
  old_bucket text;
  new_bucket text;
  -- Thay đổi cần cộng vào room_availability, bốn mảng song song.
  d_type uuid[];
  d_block timestamptz[];
  d_bucket text[];
  d_n integer[];
BEGIN
  IF TG_OP <> 'INSERT' AND OLD.counted_as IS NOT NULL THEN
    old_period := OLD.occupied; old_room := OLD.room_id;
    old_type := OLD.room_type_id; old_bucket := OLD.counted_as;
  END IF;
  IF TG_OP <> 'DELETE' AND NEW.counted_as IS NOT NULL THEN
    new_period := NEW.occupied; new_room := NEW.room_id;
    new_type := NEW.room_type_id; new_bucket := NEW.counted_as;
  END IF;
  IF (old_period, old_room, old_type, old_bucket)
    IS NOT DISTINCT FROM (new_period, new_room, new_type, new_bucket) THEN
    RETURN NULL;
  END IF;
  -- Đã gán phòng thì hạng của phòng thật mới là hạng bị chiếm (khách được nâng hạng).
  IF new_room IS NOT NULL THEN
    SELECT room_type_id INTO new_type FROM rooms WHERE id = new_room;
  END IF;

  -- Chặn đổi số phòng của hạng trong lúc đang tạo block mới.
  PERFORM 1 FROM room_types WHERE id = new_type FOR SHARE;

  WITH old_blocks AS (SELECT b FROM blocks_of(old_period) AS b),
  new_blocks AS (SELECT b FROM blocks_of(new_period) AS b),
  -- Cùng phòng thì chỉ đụng tới các block khác nhau giữa trước và sau.
  room_freed AS (
    UPDATE room_block_usage u SET stays = u.stays - 1
    WHERE u.room_id = old_room
      AND u.block_start IN (SELECT b FROM old_blocks)
      AND NOT (new_room IS NOT DISTINCT FROM old_room
        AND u.block_start IN (SELECT b FROM new_blocks))
    RETURNING u.room_type_id, u.block_start, u.stays
  ),
  room_taken AS (
    INSERT INTO room_block_usage AS u (room_id, block_start, room_type_id, stays)
    SELECT new_room, b, new_type, 1 FROM new_blocks
    WHERE new_room IS NOT NULL
      AND NOT (new_room IS NOT DISTINCT FROM old_room AND b IN (SELECT b FROM old_blocks))
    ORDER BY b
    ON CONFLICT (room_id, block_start) DO UPDATE SET stays = u.stays + 1
    RETURNING u.room_type_id, u.block_start, u.stays
  ),
  changes AS (
    SELECT room_type_id, block_start, 'booked' AS bucket, -1 AS n FROM room_freed WHERE stays = 0
    UNION ALL
    SELECT room_type_id, block_start, 'booked', 1 FROM room_taken WHERE stays = 1
    UNION ALL
    SELECT old_type, b, old_bucket, -1 FROM old_blocks WHERE old_room IS NULL
    UNION ALL
    SELECT new_type, b, new_bucket, 1 FROM new_blocks WHERE new_room IS NULL
  )
  SELECT array_agg(room_type_id), array_agg(block_start), array_agg(bucket), array_agg(n)
    INTO d_type, d_block, d_bucket, d_n FROM changes;

  DELETE FROM room_block_usage WHERE room_id = old_room AND stays = 0;

  INSERT INTO room_availability (room_type_id, block_start, total_rooms)
  SELECT t, b, (SELECT count(*) FROM rooms r WHERE r.room_type_id = t AND r.is_active)
    + retired_busy_rooms(t, b)
  FROM unnest(d_type, d_block, d_n) AS d (t, b, n)
  WHERE n > 0
  ORDER BY t, b
  ON CONFLICT DO NOTHING;

  -- Khoá các block theo một thứ tự cố định để hai transaction không chờ vòng nhau.
  PERFORM 1 FROM room_availability
  WHERE (room_type_id, block_start) IN (SELECT * FROM unnest(d_type, d_block))
  ORDER BY room_type_id, block_start
  FOR UPDATE;

  UPDATE room_availability a
  SET booked = a.booked + d.booked, held = a.held + d.held,
    -- Lượt cũ của phòng đã thôi bán co lại hoặc dài ra: phòng đó thôi hoặc lại được tính.
    -- Tính lại từ đầu chứ không cộng trừ, nên block vừa tạo ở trên không bị cộng hai lần.
    total_rooms = CASE
      WHEN a.block_start >= date_bin('30 minutes', now(), 'epoch'::timestamptz)
        AND EXISTS (
          SELECT 1 FROM rooms r WHERE r.id IN (old_room, new_room)
            AND NOT (r.is_active AND r.room_type_id = a.room_type_id)
        )
      THEN (SELECT count(*) FROM rooms r WHERE r.room_type_id = a.room_type_id AND r.is_active)
        + retired_busy_rooms(a.room_type_id, a.block_start)
      ELSE a.total_rooms
    END
  FROM (
    SELECT t, b,
      COALESCE(sum(n) FILTER (WHERE bucket = 'booked'), 0) AS booked,
      COALESCE(sum(n) FILTER (WHERE bucket = 'held'), 0) AS held
    FROM unnest(d_type, d_block, d_bucket, d_n) AS x (t, b, bucket, n)
    GROUP BY t, b
  ) d
  WHERE a.room_type_id = d.t AND a.block_start = d.b AND (d.booked <> 0 OR d.held <> 0);
  RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION rooms_refresh_totals() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  type_ids uuid[];
BEGIN
  type_ids := CASE TG_OP
    WHEN 'INSERT' THEN ARRAY[NEW.room_type_id]
    WHEN 'DELETE' THEN ARRAY[OLD.room_type_id]
    ELSE ARRAY[OLD.room_type_id, NEW.room_type_id]
  END;
  PERFORM 1 FROM room_types WHERE id = ANY (type_ids) ORDER BY id FOR NO KEY UPDATE;
  -- Giữ nguyên block đã qua: đó là lịch sử. Từ block đang chạy: phòng trống mà ngừng thì trừ
  -- ngay; phòng vừa trả rồi ngừng còn nằm trong booked nên còn được tính tới hết lượt đó.
  UPDATE room_availability a
  SET total_rooms = t.n + retired_busy_rooms(a.room_type_id, a.block_start)
  FROM (
    SELECT rt.id, (SELECT count(*) FROM rooms r WHERE r.room_type_id = rt.id AND r.is_active) AS n
    FROM room_types rt WHERE rt.id = ANY (type_ids)
  ) t
  WHERE a.room_type_id = t.id
    AND a.block_start >= date_bin('30 minutes', now(), 'epoch'::timestamptz);
  RETURN NULL;
END $$;

-- Sửa các block đã có. Chỗ nào lỡ bán vượt từ trước thì giữ tổng vừa đủ, để migration chạy
-- được và không bán thêm chỗ nào nữa.
UPDATE room_availability a
SET total_rooms = x.total
FROM (
  SELECT c.room_type_id, c.block_start, GREATEST(
    (SELECT count(*) FROM rooms r WHERE r.room_type_id = c.room_type_id AND r.is_active)
      + retired_busy_rooms(c.room_type_id, c.block_start),
    c.booked + c.held + c.blocked
  ) AS total
  FROM room_availability c
  WHERE c.block_start >= date_bin('30 minutes', now(), 'epoch'::timestamptz)
) x
WHERE a.room_type_id = x.room_type_id AND a.block_start = x.block_start
  AND a.total_rooms <> x.total;

-- Down Migration

-- Không tính lại total_rooms: trừ phòng đang dọn ra thì có thể vi phạm CHECK. Số đang có vẫn
-- đủ chỗ cho đơn đã bán, trigger bản cũ tính lại ở lần thêm hoặc ngừng phòng kế tiếp.
CREATE OR REPLACE FUNCTION booking_rooms_apply_inventory() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  -- Phần chiếm trước và sau thay đổi. Khoảng rỗng = không chiếm gì.
  old_period tstzrange := 'empty';
  new_period tstzrange := 'empty';
  old_room uuid;
  new_room uuid;
  old_type uuid;
  new_type uuid;
  old_bucket text;
  new_bucket text;
  -- Thay đổi cần cộng vào room_availability, bốn mảng song song.
  d_type uuid[];
  d_block timestamptz[];
  d_bucket text[];
  d_n integer[];
BEGIN
  IF TG_OP <> 'INSERT' AND OLD.counted_as IS NOT NULL THEN
    old_period := OLD.occupied; old_room := OLD.room_id;
    old_type := OLD.room_type_id; old_bucket := OLD.counted_as;
  END IF;
  IF TG_OP <> 'DELETE' AND NEW.counted_as IS NOT NULL THEN
    new_period := NEW.occupied; new_room := NEW.room_id;
    new_type := NEW.room_type_id; new_bucket := NEW.counted_as;
  END IF;
  IF (old_period, old_room, old_type, old_bucket)
    IS NOT DISTINCT FROM (new_period, new_room, new_type, new_bucket) THEN
    RETURN NULL;
  END IF;
  -- Đã gán phòng thì hạng của phòng thật mới là hạng bị chiếm (khách được nâng hạng).
  IF new_room IS NOT NULL THEN
    SELECT room_type_id INTO new_type FROM rooms WHERE id = new_room;
  END IF;

  -- Chặn đổi số phòng của hạng trong lúc đang tạo block mới.
  PERFORM 1 FROM room_types WHERE id = new_type FOR SHARE;

  WITH old_blocks AS (SELECT b FROM blocks_of(old_period) AS b),
  new_blocks AS (SELECT b FROM blocks_of(new_period) AS b),
  -- Cùng phòng thì chỉ đụng tới các block khác nhau giữa trước và sau.
  room_freed AS (
    UPDATE room_block_usage u SET stays = u.stays - 1
    WHERE u.room_id = old_room
      AND u.block_start IN (SELECT b FROM old_blocks)
      AND NOT (new_room IS NOT DISTINCT FROM old_room
        AND u.block_start IN (SELECT b FROM new_blocks))
    RETURNING u.room_type_id, u.block_start, u.stays
  ),
  room_taken AS (
    INSERT INTO room_block_usage AS u (room_id, block_start, room_type_id, stays)
    SELECT new_room, b, new_type, 1 FROM new_blocks
    WHERE new_room IS NOT NULL
      AND NOT (new_room IS NOT DISTINCT FROM old_room AND b IN (SELECT b FROM old_blocks))
    ORDER BY b
    ON CONFLICT (room_id, block_start) DO UPDATE SET stays = u.stays + 1
    RETURNING u.room_type_id, u.block_start, u.stays
  ),
  changes AS (
    SELECT room_type_id, block_start, 'booked' AS bucket, -1 AS n FROM room_freed WHERE stays = 0
    UNION ALL
    SELECT room_type_id, block_start, 'booked', 1 FROM room_taken WHERE stays = 1
    UNION ALL
    SELECT old_type, b, old_bucket, -1 FROM old_blocks WHERE old_room IS NULL
    UNION ALL
    SELECT new_type, b, new_bucket, 1 FROM new_blocks WHERE new_room IS NULL
  )
  SELECT array_agg(room_type_id), array_agg(block_start), array_agg(bucket), array_agg(n)
    INTO d_type, d_block, d_bucket, d_n FROM changes;

  DELETE FROM room_block_usage WHERE room_id = old_room AND stays = 0;

  INSERT INTO room_availability (room_type_id, block_start, total_rooms)
  SELECT t, b, (SELECT count(*) FROM rooms r WHERE r.room_type_id = t AND r.is_active)
  FROM unnest(d_type, d_block, d_n) AS d (t, b, n)
  WHERE n > 0
  ORDER BY t, b
  ON CONFLICT DO NOTHING;

  -- Khoá các block theo một thứ tự cố định để hai transaction không chờ vòng nhau.
  PERFORM 1 FROM room_availability
  WHERE (room_type_id, block_start) IN (SELECT * FROM unnest(d_type, d_block))
  ORDER BY room_type_id, block_start
  FOR UPDATE;

  UPDATE room_availability a
  SET booked = a.booked + d.booked, held = a.held + d.held
  FROM (
    SELECT t, b,
      COALESCE(sum(n) FILTER (WHERE bucket = 'booked'), 0) AS booked,
      COALESCE(sum(n) FILTER (WHERE bucket = 'held'), 0) AS held
    FROM unnest(d_type, d_block, d_bucket, d_n) AS x (t, b, bucket, n)
    GROUP BY t, b
  ) d
  WHERE a.room_type_id = d.t AND a.block_start = d.b AND (d.booked <> 0 OR d.held <> 0);
  RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION rooms_refresh_totals() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  type_ids uuid[];
BEGIN
  type_ids := CASE TG_OP
    WHEN 'INSERT' THEN ARRAY[NEW.room_type_id]
    WHEN 'DELETE' THEN ARRAY[OLD.room_type_id]
    ELSE ARRAY[OLD.room_type_id, NEW.room_type_id]
  END;
  PERFORM 1 FROM room_types WHERE id = ANY (type_ids) ORDER BY id FOR NO KEY UPDATE;
  -- Giữ nguyên block đã qua: đó là lịch sử. Block đang chạy chỉ tăng, không giảm:
  -- phòng vừa trả rồi ngừng vẫn đã bận trong block này.
  UPDATE room_availability a
  SET total_rooms = CASE WHEN a.block_start > now() THEN t.n ELSE GREATEST(a.total_rooms, t.n) END
  FROM (
    SELECT rt.id, (SELECT count(*) FROM rooms r WHERE r.room_type_id = rt.id AND r.is_active) AS n
    FROM room_types rt WHERE rt.id = ANY (type_ids)
  ) t
  WHERE a.room_type_id = t.id
    AND a.block_start >= date_bin('30 minutes', now(), 'epoch'::timestamptz);
  RETURN NULL;
END $$;

DROP FUNCTION retired_busy_rooms(uuid, timestamptz);
DROP INDEX room_block_usage_type_block_idx;
