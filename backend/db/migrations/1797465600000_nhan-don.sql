-- Up Migration

-- Đơn này có cần lễ tân bấm "Nhận đơn" không. Code tạo đơn thay khách đặt true ngay khi INSERT;
-- đơn nhân viên tự nhập giữ false vì người nhập đã biết. Không nhận giá trị này từ client.
ALTER TABLE bookings ADD COLUMN needs_ack boolean NOT NULL DEFAULT false;

-- Quầy đã thấy đơn chưa. Trục riêng, không ảnh hưởng hiệu lực của đơn hay tồn phòng.
-- Dòng do trigger mở và đóng; code chỉ chuyển waiting -> acknowledged.
-- THỨ TỰ KHOÁ: phải khoá dòng bookings trước rồi mới đụng bảng này. Ghi outbox cần khoá dòng
-- bookings, nên làm ngược sẽ deadlock với huỷ đơn.
CREATE TABLE booking_acks (
  booking_id uuid PRIMARY KEY,
  hotel_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'waiting'
    CHECK (status IN ('waiting', 'acknowledged', 'closed')),
  waiting_since timestamptz NOT NULL,
  -- Tới giờ này mà chưa ai nhận thì báo lại bằng SMS/Zalo (chưa làm).
  escalate_at timestamptz NOT NULL,
  acknowledged_at timestamptz,
  acknowledged_by uuid,
  escalated_at timestamptz,
  FOREIGN KEY (booking_id, hotel_id) REFERENCES bookings (id, hotel_id),
  FOREIGN KEY (acknowledged_by, hotel_id) REFERENCES staff (id, hotel_id),
  CONSTRAINT booking_acks_acknowledged_fields CHECK (
    (status = 'acknowledged') = (acknowledged_at IS NOT NULL)
    AND (status = 'acknowledged') = (acknowledged_by IS NOT NULL)
  )
);
CREATE INDEX booking_acks_escalate_idx ON booking_acks (escalate_at)
  WHERE status = 'waiting' AND escalated_at IS NULL;
CREATE INDEX booking_acks_waiting_idx ON booking_acks (hotel_id) WHERE status = 'waiting';

CREATE FUNCTION booking_acks_check_transition() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'Nhan don khong duoc chuyen tu % sang %', OLD.status, NEW.status
    USING ERRCODE = 'check_violation', CONSTRAINT = 'booking_acks_status_transition';
END $$;
CREATE TRIGGER booking_acks_status_transition BEFORE UPDATE OF status ON booking_acks
  FOR EACH ROW WHEN (OLD.status <> 'waiting' AND OLD.status <> NEW.status)
  EXECUTE FUNCTION booking_acks_check_transition();

-- 60 giây tính từ lúc đơn 'confirmed', theo đồng hồ PostgreSQL.
CREATE FUNCTION bookings_open_ack() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  opened_at timestamptz := clock_timestamp();
BEGIN
  INSERT INTO booking_acks (booking_id, hotel_id, waiting_since, escalate_at)
  VALUES (NEW.id, NEW.hotel_id, opened_at, opened_at + interval '60 seconds');
  RETURN NULL;
END $$;
CREATE TRIGGER bookings_open_ack_insert AFTER INSERT ON bookings
  FOR EACH ROW WHEN (NEW.needs_ack AND NEW.status = 'confirmed')
  EXECUTE FUNCTION bookings_open_ack();
CREATE TRIGGER bookings_open_ack_update AFTER UPDATE OF status ON bookings
  FOR EACH ROW WHEN (NEW.needs_ack AND NEW.status = 'confirmed' AND OLD.status <> 'confirmed')
  EXECUTE FUNCTION bookings_open_ack();

CREATE FUNCTION bookings_close_ack() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  UPDATE booking_acks SET status = 'closed' WHERE booking_id = NEW.id AND status = 'waiting';
  RETURN NULL;
END $$;
CREATE TRIGGER bookings_close_ack AFTER UPDATE OF status ON bookings
  FOR EACH ROW WHEN (NEW.status IN ('cancelled', 'expired') AND OLD.status <> NEW.status)
  EXECUTE FUNCTION bookings_close_ack();

-- Thêm loại sự kiện booking.acknowledged, để các máy khác ở quầy tắt chuông.
CREATE FUNCTION booking_acks_write_outbox() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO outbox_events (hotel_id, booking_id, type)
  VALUES (NEW.hotel_id, NEW.booking_id, 'booking.acknowledged');
  RETURN NULL;
END $$;
CREATE TRIGGER booking_acks_outbox AFTER UPDATE OF status ON booking_acks
  FOR EACH ROW WHEN (NEW.status = 'acknowledged' AND OLD.status <> 'acknowledged')
  EXECUTE FUNCTION booking_acks_write_outbox();

-- Down Migration

DROP TRIGGER bookings_close_ack ON bookings;
DROP TRIGGER bookings_open_ack_update ON bookings;
DROP TRIGGER bookings_open_ack_insert ON bookings;
DROP FUNCTION bookings_close_ack();
DROP FUNCTION bookings_open_ack();
DROP TABLE booking_acks;
DROP FUNCTION booking_acks_write_outbox();
DROP FUNCTION booking_acks_check_transition();
-- Code cũ không biết loại sự kiện này.
DELETE FROM outbox_events WHERE type = 'booking.acknowledged';
ALTER TABLE bookings DROP COLUMN needs_ack;
