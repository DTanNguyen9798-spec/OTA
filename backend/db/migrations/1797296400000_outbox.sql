-- Up Migration

-- Sự kiện chờ đẩy ra ngoài (thông báo lễ tân, Redis). Trigger ghi cùng transaction với thay
-- đổi của booking: booking rollback thì không có sự kiện, commit thì chắc chắn có.
-- Gửi xong là xoá dòng, nên bảng chỉ chứa việc còn tồn.
-- RIÊNG TƯ: chỉ chứa ID. Không thêm biệt danh, số điện thoại hay ghi chú vào đây.
CREATE TABLE outbox_events (
  -- Trigger chạy khi đang khoá dòng booking, nên trong một booking id luôn tăng đúng thứ tự.
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  booking_id uuid NOT NULL REFERENCES bookings (id),
  -- booking.held | booking.confirmed | booking.cancelled | booking.expired
  type text NOT NULL,
  attempts integer NOT NULL DEFAULT 0,
  -- Chưa tới giờ này thì chưa worker nào được nhận (đang có worker giữ, hoặc chờ thử lại).
  available_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX outbox_events_booking_idx ON outbox_events (booking_id, id);

CREATE FUNCTION bookings_write_outbox() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO outbox_events (hotel_id, booking_id, type)
  VALUES (NEW.hotel_id, NEW.id, 'booking.' || NEW.status);
  RETURN NULL;
END $$;

CREATE TRIGGER bookings_outbox_insert AFTER INSERT ON bookings
  FOR EACH ROW EXECUTE FUNCTION bookings_write_outbox();
CREATE TRIGGER bookings_outbox_update AFTER UPDATE OF status ON bookings
  FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION bookings_write_outbox();

-- Down Migration

DROP TRIGGER bookings_outbox_update ON bookings;
DROP TRIGGER bookings_outbox_insert ON bookings;
DROP FUNCTION bookings_write_outbox();
DROP TABLE outbox_events;
