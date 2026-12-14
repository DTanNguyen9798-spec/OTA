-- Up Migration

-- Tồn phòng theo hạng, mỗi dòng là một block 30 phút. Thiếu dòng = chưa bán phòng nào.
-- Số đếm do trigger cập nhật trong cùng transaction với booking_rooms, nên không thể lệch
-- vì code quên cập nhật. Không sửa booked/held bằng tay.
CREATE TABLE room_availability (
  room_type_id uuid NOT NULL REFERENCES room_types (id),
  block_start timestamptz NOT NULL,
  total_rooms integer NOT NULL CHECK (total_rooms >= 0),
  booked integer NOT NULL DEFAULT 0 CHECK (booked >= 0),
  held integer NOT NULL DEFAULT 0 CHECK (held >= 0),
  -- Phòng khoá không bán (bảo trì, chừa khách đêm). TBD: chờ chốt quy tắc chừa phòng.
  blocked integer NOT NULL DEFAULT 0 CHECK (blocked >= 0),
  PRIMARY KEY (room_type_id, block_start),
  CHECK (block_start = date_bin('30 minutes', block_start, 'epoch'::timestamptz)),
  -- CHỐNG BÁN VƯỢT: tổng đã bán, đang giữ và khoá không vượt số phòng của hạng.
  CONSTRAINT room_availability_capacity CHECK (booked + held + blocked <= total_rooms)
);

-- Phòng thật nào bận ở block nào. Hai lượt nối nhau trong một phòng có thể cùng chạm một
-- block (ra 16:10, vào 16:15) nhưng vẫn chỉ là MỘT phòng bận, nên phải đếm theo phòng.
CREATE TABLE room_block_usage (
  room_id uuid NOT NULL REFERENCES rooms (id),
  block_start timestamptz NOT NULL,
  -- Hạng lúc bắt đầu bận: phòng đổi hạng về sau không làm dịch số đếm cũ.
  room_type_id uuid NOT NULL REFERENCES room_types (id),
  stays integer NOT NULL CHECK (stays >= 0),
  PRIMARY KEY (room_id, block_start)
);

-- Lượt ở đang được đếm vào đâu; NULL = không chiếm phòng.
-- Đã gán phòng thì luôn là 'booked' và đếm qua room_block_usage.
ALTER TABLE booking_rooms
  ADD COLUMN counted_as text CHECK (counted_as IN ('held', 'booked'));

-- Khoảng lẻ được nới ra trọn block: 14:10-16:05 chiếm từ block 14:00 đến hết block 16:00.
CREATE FUNCTION blocks_of(period tstzrange) RETURNS SETOF timestamptz
LANGUAGE sql STABLE AS $$
  SELECT generate_series(
    date_bin('30 minutes', lower(period), 'epoch'::timestamptz),
    upper(period) - interval '1 microsecond',
    interval '30 minutes'
  )
  WHERE NOT isempty(period)
$$;

-- Chạy sau booking_rooms_guard (theo thứ tự tên trigger), khi occupied đã được tính.
CREATE FUNCTION booking_rooms_set_counted() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  room_is_active boolean;
BEGIN
  IF NEW.status NOT IN ('reserved', 'checked_in', 'checked_out') THEN
    NEW.counted_as := NULL;
    RETURN NEW;
  END IF;

  IF NEW.room_id IS NULL THEN
    SELECT CASE status WHEN 'held' THEN 'held' ELSE 'booked' END
      INTO NEW.counted_as FROM bookings WHERE id = NEW.booking_id;
    RETURN NEW;
  END IF;

  NEW.counted_as := 'booked';
  -- Bắt đầu chiếm phòng: gán mới, đổi phòng, hoặc khách no-show quay lại.
  IF TG_OP = 'INSERT' OR NEW.room_id IS DISTINCT FROM OLD.room_id OR OLD.counted_as IS NULL THEN
    SELECT is_active INTO room_is_active
      FROM rooms WHERE id = NEW.room_id AND hotel_id = NEW.hotel_id FOR SHARE;
    IF NOT room_is_active THEN
      RAISE EXCEPTION 'luot o: phong dang ngung hoat dong'
        USING ERRCODE = 'check_violation', CONSTRAINT = 'booking_rooms_room_active';
    END IF;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER booking_rooms_inventory_set BEFORE INSERT OR UPDATE ON booking_rooms
  FOR EACH ROW EXECUTE FUNCTION booking_rooms_set_counted();

CREATE FUNCTION booking_rooms_apply_inventory() RETURNS trigger LANGUAGE plpgsql AS $$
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

CREATE TRIGGER booking_rooms_inventory_apply AFTER INSERT OR UPDATE OR DELETE ON booking_rooms
  FOR EACH ROW EXECUTE FUNCTION booking_rooms_apply_inventory();

-- Xác nhận booking đang giữ chỗ: chuyển số đếm từ held sang booked.
CREATE FUNCTION bookings_recount_rooms() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  UPDATE booking_rooms SET status = status WHERE booking_id = NEW.id;
  RETURN NULL;
END $$;

CREATE TRIGGER bookings_recount_rooms AFTER UPDATE OF status ON bookings
  FOR EACH ROW WHEN (OLD.status = 'held' AND NEW.status = 'confirmed')
  EXECUTE FUNCTION bookings_recount_rooms();

-- Thêm, ngừng, hoặc đổi hạng phòng.
CREATE FUNCTION rooms_check_in_use() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM booking_rooms
    WHERE room_id = NEW.id AND status IN ('reserved', 'checked_in')
  ) THEN
    RAISE EXCEPTION 'phong dang co khach hoac booking, hay chuyen phong truoc'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'rooms_in_use';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER rooms_check_in_use BEFORE UPDATE OF is_active, room_type_id ON rooms
  FOR EACH ROW
  WHEN ((OLD.is_active AND NOT NEW.is_active) OR OLD.room_type_id <> NEW.room_type_id)
  EXECUTE FUNCTION rooms_check_in_use();

CREATE FUNCTION rooms_refresh_totals() RETURNS trigger LANGUAGE plpgsql AS $$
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

CREATE TRIGGER rooms_refresh_totals
  AFTER INSERT OR DELETE OR UPDATE OF is_active, room_type_id ON rooms
  FOR EACH ROW EXECUTE FUNCTION rooms_refresh_totals();

-- Đếm các lượt ở đã có từ trước migration này.
UPDATE booking_rooms SET status = status;

-- Down Migration

DROP TRIGGER rooms_refresh_totals ON rooms;
DROP TRIGGER rooms_check_in_use ON rooms;
DROP TRIGGER bookings_recount_rooms ON bookings;
DROP TRIGGER booking_rooms_inventory_apply ON booking_rooms;
DROP TRIGGER booking_rooms_inventory_set ON booking_rooms;
DROP FUNCTION rooms_refresh_totals();
DROP FUNCTION rooms_check_in_use();
DROP FUNCTION bookings_recount_rooms();
DROP FUNCTION booking_rooms_apply_inventory();
DROP FUNCTION booking_rooms_set_counted();
DROP FUNCTION blocks_of(tstzrange);
ALTER TABLE booking_rooms DROP COLUMN counted_as;
DROP TABLE room_block_usage;
DROP TABLE room_availability;
