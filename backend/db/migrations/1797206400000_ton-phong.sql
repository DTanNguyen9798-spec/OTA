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

-- Phần mỗi lượt ở đang chiếm trong room_availability, để trừ lại đúng bằng lúc cộng.
ALTER TABLE booking_rooms
  ADD COLUMN counted_as text CHECK (counted_as IN ('held', 'booked')),
  ADD COLUMN counted_room_type_id uuid REFERENCES room_types (id);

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
  room record;
BEGIN
  IF NEW.status NOT IN ('reserved', 'checked_in', 'checked_out') THEN
    NEW.counted_as := NULL;
    NEW.counted_room_type_id := NULL;
    RETURN NEW;
  END IF;

  SELECT CASE status WHEN 'held' THEN 'held' ELSE 'booked' END
    INTO NEW.counted_as FROM bookings WHERE id = NEW.booking_id;

  -- Đã gán phòng thì tính vào hạng của phòng thật: khách Standard được nâng lên
  -- phòng Deluxe thì Deluxe bớt một phòng và Standard có lại một phòng.
  NEW.counted_room_type_id := NEW.room_type_id;
  IF NEW.room_id IS NOT NULL THEN
    SELECT room_type_id, is_active INTO room
      FROM rooms WHERE id = NEW.room_id AND hotel_id = NEW.hotel_id FOR SHARE;
    IF FOUND THEN
      IF NOT room.is_active
        AND (TG_OP = 'INSERT' OR NEW.room_id IS DISTINCT FROM OLD.room_id) THEN
        RAISE EXCEPTION 'luot o: phong dang ngung hoat dong'
          USING ERRCODE = 'check_violation', CONSTRAINT = 'booking_rooms_room_active';
      END IF;
      NEW.counted_room_type_id := room.room_type_id;
    END IF;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER booking_rooms_inventory_set BEFORE INSERT OR UPDATE ON booking_rooms
  FOR EACH ROW EXECUTE FUNCTION booking_rooms_set_counted();

CREATE FUNCTION booking_rooms_apply_inventory() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  -- Biến NULL thay cho OLD/NEW không tồn tại ở INSERT/DELETE.
  before_row booking_rooms;
  after_row booking_rooms;
BEGIN
  IF TG_OP <> 'INSERT' THEN before_row := OLD; END IF;
  IF TG_OP <> 'DELETE' THEN after_row := NEW; END IF;

  IF before_row.counted_as IS NOT DISTINCT FROM after_row.counted_as
    AND before_row.counted_room_type_id IS NOT DISTINCT FROM after_row.counted_room_type_id
    AND before_row.occupied IS NOT DISTINCT FROM after_row.occupied THEN
    RETURN NULL;
  END IF;

  -- Chặn đổi số phòng của hạng trong lúc đang tạo block mới.
  PERFORM 1 FROM room_types
    WHERE id IN (before_row.counted_room_type_id, after_row.counted_room_type_id)
    ORDER BY id FOR SHARE;

  IF after_row.counted_as IS NOT NULL THEN
    INSERT INTO room_availability (room_type_id, block_start, total_rooms)
    SELECT after_row.counted_room_type_id, b,
      (SELECT count(*) FROM rooms
        WHERE room_type_id = after_row.counted_room_type_id AND is_active)
    FROM blocks_of(after_row.occupied) AS b
    ORDER BY b
    ON CONFLICT DO NOTHING;
  END IF;

  -- Khoá các block theo một thứ tự cố định để hai transaction không chờ vòng nhau.
  PERFORM 1 FROM room_availability
  WHERE (before_row.counted_as IS NOT NULL
      AND room_type_id = before_row.counted_room_type_id
      AND block_start IN (SELECT blocks_of(before_row.occupied)))
    OR (after_row.counted_as IS NOT NULL
      AND room_type_id = after_row.counted_room_type_id
      AND block_start IN (SELECT blocks_of(after_row.occupied)))
  ORDER BY room_type_id, block_start
  FOR UPDATE;

  UPDATE room_availability a
  SET booked = a.booked + d.booked, held = a.held + d.held
  FROM (
    SELECT room_type_id, block_start,
      COALESCE(sum(n) FILTER (WHERE bucket = 'booked'), 0) AS booked,
      COALESCE(sum(n) FILTER (WHERE bucket = 'held'), 0) AS held
    FROM (
      SELECT before_row.counted_room_type_id AS room_type_id, b AS block_start,
        before_row.counted_as AS bucket, -1 AS n
      FROM blocks_of(before_row.occupied) AS b WHERE before_row.counted_as IS NOT NULL
      UNION ALL
      SELECT after_row.counted_room_type_id, b, after_row.counted_as, 1
      FROM blocks_of(after_row.occupied) AS b WHERE after_row.counted_as IS NOT NULL
    ) changes
    GROUP BY room_type_id, block_start
  ) d
  WHERE a.room_type_id = d.room_type_id AND a.block_start = d.block_start
    AND (d.booked <> 0 OR d.held <> 0);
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
  PERFORM 1 FROM room_types WHERE id = ANY (type_ids) ORDER BY id FOR UPDATE;
  -- Giữ nguyên block đã qua: đó là lịch sử.
  UPDATE room_availability a
  SET total_rooms = (
    SELECT count(*) FROM rooms r WHERE r.room_type_id = a.room_type_id AND r.is_active
  )
  WHERE a.room_type_id = ANY (type_ids)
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
ALTER TABLE booking_rooms DROP COLUMN counted_as, DROP COLUMN counted_room_type_id;
DROP TABLE room_availability;
