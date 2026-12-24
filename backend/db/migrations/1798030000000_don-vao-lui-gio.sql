-- Up Migration

-- ---------------------------------------------------------------------------
-- Đơn chưa gán phòng có giờ vào lùi về trước bị báo hết phòng oan. Ví dụ: hạng có 2 phòng, cả
-- hai có khách, trả cách đây 70 phút. Quầy nhập đơn kênh vào từ 90 phút trước, ra sau 60 phút
-- nữa: từ bây giờ còn 2 phòng trống, nhưng block 90 phút trước đã kín nên CHECK chặn.
--
-- Nay lượt còn kéo tới block đang chạy (upper(occupied), gồm cả phút dọn) thì ở các block ĐÃ KẾT
-- THÚC cũng được nới total_rooms = GREATEST(total_rooms, booked + held + blocked sau thay đổi),
-- như lượt đã gán phòng ở 1798000000000. Còn phòng hay không do các block từ block đang chạy
-- quyết định; ở đó cách tính và CHECK giữ nguyên, nên không bán vượt được.
-- Lượt chưa gán phòng nằm trọn trong các block đã qua vẫn bị chặn như cũ khi hạng đã kín.
-- BookingService.findAvailability dùng cùng quy tắc: sửa một bên phải sửa bên kia.
-- Chép nguyên hàm của 1798000000000, chỉ thêm một điều kiện ở chỗ tính total_rooms.
-- ---------------------------------------------------------------------------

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
    -- Block đã qua (lịch sử): lượt đã gán phòng, còn kéo tới block đang chạy, hoặc dính phòng
    -- đã thôi bán, thì chỉ nới vừa đủ chỗ cho lượt đó, không bao giờ giảm. Phòng đang bán lại
    -- vẫn có thể có block đã qua mang tổng của lúc nó ngừng.
    -- Từ block đang chạy: lượt cũ của phòng đã thôi bán co lại hoặc dài ra thì tính lại từ đầu
    -- chứ không cộng trừ, nên block vừa tạo ở trên không bị cộng hai lần.
    total_rooms = CASE
      WHEN a.block_start < date_bin('30 minutes', now(), 'epoch'::timestamptz) THEN
        CASE
          WHEN new_room IS NOT NULL
            OR upper(new_period) > date_bin('30 minutes', now(), 'epoch'::timestamptz)
            OR EXISTS (
              SELECT 1 FROM rooms r WHERE r.id IN (old_room, new_room)
                AND NOT (r.is_active AND r.room_type_id = a.room_type_id)
            )
          THEN GREATEST(a.total_rooms, a.booked + d.booked + a.held + d.held + a.blocked)
          ELSE a.total_rooms
        END
      WHEN EXISTS (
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

-- Down Migration

-- Trả hàm về bản 1798000000000. Không giảm lại total_rooms của block đã qua đã được nới: giảm có
-- thể vi phạm CHECK với lượt đã nhập.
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
    -- Block đã qua (lịch sử): lượt đã gán phòng, hoặc dính phòng đã thôi bán, thì chỉ nới vừa
    -- đủ chỗ cho lượt đó, không bao giờ giảm. Phòng đang bán lại vẫn có thể có block đã qua
    -- mang tổng của lúc nó ngừng.
    -- Từ block đang chạy: lượt cũ của phòng đã thôi bán co lại hoặc dài ra thì tính lại từ đầu
    -- chứ không cộng trừ, nên block vừa tạo ở trên không bị cộng hai lần.
    total_rooms = CASE
      WHEN a.block_start < date_bin('30 minutes', now(), 'epoch'::timestamptz) THEN
        CASE
          WHEN new_room IS NOT NULL OR EXISTS (
              SELECT 1 FROM rooms r WHERE r.id IN (old_room, new_room)
                AND NOT (r.is_active AND r.room_type_id = a.room_type_id)
            )
          THEN GREATEST(a.total_rooms, a.booked + d.booked + a.held + d.held + a.blocked)
          ELSE a.total_rooms
        END
      WHEN EXISTS (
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
