-- Up Migration

-- Báo quầy khác khi nhận phòng, trả phòng, chuyển phòng (docs/nghiep-vu-khach-san.md, Outbox).
-- Cùng transaction với booking_rooms, giống bookings_write_outbox. Chỉ chứa ID.
--   booking.checked_in   lượt ở chuyển sang checked_in
--   booking.checked_out  lượt ở chuyển sang checked_out (kể cả lượt cũ khi chuyển phòng)
--   booking.room_moved   thêm lượt mới có moved_from_id
CREATE FUNCTION booking_rooms_write_outbox() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  event_type text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.moved_from_id IS NULL THEN RETURN NULL; END IF;
    event_type := 'booking.room_moved';
  ELSIF NEW.status = 'checked_in' THEN
    event_type := 'booking.checked_in';
  ELSIF NEW.status = 'checked_out' THEN
    event_type := 'booking.checked_out';
  ELSE
    RETURN NULL;
  END IF;
  INSERT INTO outbox_events (hotel_id, booking_id, type)
  VALUES (NEW.hotel_id, NEW.booking_id, event_type);
  RETURN NULL;
END $$;

CREATE TRIGGER booking_rooms_outbox_insert AFTER INSERT ON booking_rooms
  FOR EACH ROW WHEN (NEW.moved_from_id IS NOT NULL)
  EXECUTE FUNCTION booking_rooms_write_outbox();
CREATE TRIGGER booking_rooms_outbox_update AFTER UPDATE OF status ON booking_rooms
  FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status
    AND NEW.status IN ('checked_in', 'checked_out'))
  EXECUTE FUNCTION booking_rooms_write_outbox();

-- Down Migration

DROP TRIGGER booking_rooms_outbox_update ON booking_rooms;
DROP TRIGGER booking_rooms_outbox_insert ON booking_rooms;
DROP FUNCTION booking_rooms_write_outbox();
