-- Up Migration

-- ---------------------------------------------------------------------------
-- Khoá kỳ đối soát theo khách sạn và kênh (câu 52, 68, docs/nghiep-vu-khach-san.md mục 3).
-- Có dòng = kỳ đang khoá: mọi thay đổi làm đổi số đối soát của đơn có ngày ra trong kỳ bị
-- chặn ở đây, cho mọi đường ghi. Mở khoá là xoá dòng; ai khoá, ai mở nằm ở audit_log.
-- ---------------------------------------------------------------------------
CREATE TABLE settlement_locks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  channel_code text NOT NULL REFERENCES channels (code),
  -- Tính cả hai đầu, theo ngày ở múi giờ khách sạn.
  period_from date NOT NULL,
  period_to date NOT NULL,
  locked_by uuid NOT NULL,
  locked_at timestamptz NOT NULL DEFAULT now(),
  CHECK (period_from <= period_to),
  FOREIGN KEY (locked_by, hotel_id) REFERENCES staff (id, hotel_id),
  CONSTRAINT settlement_locks_no_overlap EXCLUDE USING gist (
    hotel_id WITH =, channel_code WITH =,
    daterange(period_from, period_to, '[]') WITH &&
  )
);

-- Kỳ đối soát của kênh chứa ngày `p_day`. Cả tháng dùng một kiểu kỳ, theo điều khoản có hiệu
-- lực ngày 1: điều khoản đổi kỳ giữa tháng thì áp từ tháng sau, để hai kỳ không chồng nhau.
-- Chưa ghi kỳ thì coi là nửa tháng (01–15, 16–cuối tháng).
CREATE FUNCTION settlement_period(
  p_hotel uuid, p_channel text, p_day date, OUT period_from date, OUT period_to date
) LANGUAGE sql STABLE AS $$
  SELECT
    CASE WHEN cycle = 'semi_monthly' AND p_day >= m.first_day + 15
      THEN m.first_day + 15 ELSE m.first_day END,
    CASE WHEN cycle = 'semi_monthly' AND p_day < m.first_day + 15
      THEN m.first_day + 14 ELSE (m.first_day + interval '1 month - 1 day')::date END
  FROM (SELECT date_trunc('month', p_day)::date AS first_day) m,
    LATERAL (SELECT COALESCE((
      SELECT t.settlement_cycle FROM channel_terms t
      WHERE t.hotel_id = p_hotel AND t.channel_code = p_channel AND t.effective_from <= m.first_day
      ORDER BY t.effective_from DESC LIMIT 1), 'semi_monthly') AS cycle) c
$$;

-- Khoá tư vấn: thay đổi đơn giữ khoá chung, khoá/mở kỳ giữ khoá riêng (SettlementLockService).
-- Khoá kỳ xong thì không còn thay đổi dở nào lọt qua.
CREATE FUNCTION settlement_lock_key(p_hotel uuid, p_channel text) RETURNS bigint
LANGUAGE sql IMMUTABLE AS $$
  SELECT hashtextextended('settlement_lock:' || p_hotel || ':' || p_channel, 0)
$$;

-- Báo lỗi khi đơn đang có ngày ra trong một kỳ đã khoá. Ngày ra tính như booking_settlement.
-- Đơn chưa từng xác nhận không có số đối soát nên bỏ qua: dọn giữ chỗ hết hạn không được kẹt.
CREATE FUNCTION settlement_assert_unlocked(p_booking uuid) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  v record;
BEGIN
  SELECT b.hotel_id, b.channel_code, (now() AT TIME ZONE h.timezone)::date AS today,
    (SELECT (max(COALESCE(br.checked_out_at, br.ends_at)) AT TIME ZONE h.timezone)::date
     FROM booking_rooms br WHERE br.booking_id = b.id) AS settle_on
  INTO v
  FROM bookings b JOIN hotels h ON h.id = b.hotel_id
  WHERE b.id = p_booking AND b.confirmed_at IS NOT NULL;
  -- Chỉ khoá được kỳ đã hết. Đơn ra hôm nay vẫn kiểm: kỳ có thể hết lúc nửa đêm khi đang ghi dở.
  IF v.settle_on IS NULL OR v.settle_on > v.today THEN
    RETURN;
  END IF;
  PERFORM pg_advisory_xact_lock_shared(settlement_lock_key(v.hotel_id, v.channel_code));
  IF EXISTS (
    SELECT 1 FROM settlement_locks l
    WHERE l.hotel_id = v.hotel_id AND l.channel_code = v.channel_code
      AND v.settle_on BETWEEN l.period_from AND l.period_to
  ) THEN
    RAISE EXCEPTION 'don thuoc ky doi soat da khoa'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'settlement_period_locked';
  END IF;
END $$;

CREATE FUNCTION bookings_settlement_lock() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM settlement_assert_unlocked(NEW.id);
  RETURN NEW;
END $$;

-- Kiểm cả trước (kênh cũ khi đổi kênh) lẫn sau.
CREATE TRIGGER bookings_settlement_lock_before BEFORE UPDATE ON bookings
  FOR EACH ROW WHEN (
    OLD.status IS DISTINCT FROM NEW.status
    OR OLD.channel_code IS DISTINCT FROM NEW.channel_code
    OR OLD.list_price_vnd IS DISTINCT FROM NEW.list_price_vnd
    OR OLD.hotel_discount_vnd IS DISTINCT FROM NEW.hotel_discount_vnd
    OR OLD.channel_discount_vnd IS DISTINCT FROM NEW.channel_discount_vnd
    OR OLD.non_refundable IS DISTINCT FROM NEW.non_refundable
    OR OLD.confirmed_at IS DISTINCT FROM NEW.confirmed_at
    OR OLD.cancelled_at IS DISTINCT FROM NEW.cancelled_at
    OR OLD.free_cancel_minutes IS DISTINCT FROM NEW.free_cancel_minutes
  )
  EXECUTE FUNCTION bookings_settlement_lock();
CREATE TRIGGER bookings_settlement_lock_after AFTER UPDATE ON bookings
  FOR EACH ROW WHEN (
    OLD.status IS DISTINCT FROM NEW.status
    OR OLD.channel_code IS DISTINCT FROM NEW.channel_code
    OR OLD.list_price_vnd IS DISTINCT FROM NEW.list_price_vnd
    OR OLD.hotel_discount_vnd IS DISTINCT FROM NEW.hotel_discount_vnd
    OR OLD.channel_discount_vnd IS DISTINCT FROM NEW.channel_discount_vnd
    OR OLD.non_refundable IS DISTINCT FROM NEW.non_refundable
    OR OLD.confirmed_at IS DISTINCT FROM NEW.confirmed_at
    OR OLD.cancelled_at IS DISTINCT FROM NEW.cancelled_at
    OR OLD.free_cancel_minutes IS DISTINCT FROM NEW.free_cancel_minutes
  )
  EXECUTE FUNCTION bookings_settlement_lock();

-- Kiểm cả trước (đơn đang nằm trong kỳ khoá) lẫn sau (đơn bị dời vào kỳ khoá).
CREATE FUNCTION booking_rooms_settlement_lock() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM settlement_assert_unlocked(OLD.booking_id);
    RETURN OLD;
  END IF;
  PERFORM settlement_assert_unlocked(NEW.booking_id);
  RETURN NEW;
END $$;

CREATE TRIGGER booking_rooms_settlement_lock_before BEFORE UPDATE ON booking_rooms
  FOR EACH ROW WHEN (
    OLD.status IS DISTINCT FROM NEW.status
    OR OLD.starts_at IS DISTINCT FROM NEW.starts_at
    OR OLD.ends_at IS DISTINCT FROM NEW.ends_at
    OR OLD.checked_out_at IS DISTINCT FROM NEW.checked_out_at
  )
  EXECUTE FUNCTION booking_rooms_settlement_lock();
CREATE TRIGGER booking_rooms_settlement_lock_after AFTER UPDATE ON booking_rooms
  FOR EACH ROW WHEN (
    OLD.status IS DISTINCT FROM NEW.status
    OR OLD.starts_at IS DISTINCT FROM NEW.starts_at
    OR OLD.ends_at IS DISTINCT FROM NEW.ends_at
    OR OLD.checked_out_at IS DISTINCT FROM NEW.checked_out_at
  )
  EXECUTE FUNCTION booking_rooms_settlement_lock();
-- Thêm lượt ở: kiểm trước (đơn đang ở kỳ khoá, lượt mới có thể kéo nó ra kỳ khác) và sau.
CREATE TRIGGER booking_rooms_settlement_lock_insert_before BEFORE INSERT ON booking_rooms
  FOR EACH ROW EXECUTE FUNCTION booking_rooms_settlement_lock();
CREATE TRIGGER booking_rooms_settlement_lock_insert AFTER INSERT ON booking_rooms
  FOR EACH ROW EXECUTE FUNCTION booking_rooms_settlement_lock();
CREATE TRIGGER booking_rooms_settlement_lock_delete BEFORE DELETE ON booking_rooms
  FOR EACH ROW EXECUTE FUNCTION booking_rooms_settlement_lock();

CREATE FUNCTION payments_settlement_lock() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM settlement_assert_unlocked(NEW.booking_id);
  RETURN NEW;
END $$;

CREATE TRIGGER payments_settlement_lock BEFORE INSERT ON payments
  FOR EACH ROW EXECUTE FUNCTION payments_settlement_lock();

-- Down Migration

DROP TRIGGER payments_settlement_lock ON payments;
DROP FUNCTION payments_settlement_lock();
DROP TRIGGER booking_rooms_settlement_lock_delete ON booking_rooms;
DROP TRIGGER booking_rooms_settlement_lock_insert ON booking_rooms;
DROP TRIGGER booking_rooms_settlement_lock_insert_before ON booking_rooms;
DROP TRIGGER booking_rooms_settlement_lock_after ON booking_rooms;
DROP TRIGGER booking_rooms_settlement_lock_before ON booking_rooms;
DROP FUNCTION booking_rooms_settlement_lock();
DROP TRIGGER bookings_settlement_lock_after ON bookings;
DROP TRIGGER bookings_settlement_lock_before ON bookings;
DROP FUNCTION bookings_settlement_lock();
DROP FUNCTION settlement_assert_unlocked(uuid);
DROP FUNCTION settlement_lock_key(uuid, text);
DROP FUNCTION settlement_period(uuid, text, date);
DROP TABLE settlement_locks;
