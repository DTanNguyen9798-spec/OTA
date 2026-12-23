-- Up Migration

-- ---------------------------------------------------------------------------
-- Ai huỷ đơn (câu 70, docs/nghiep-vu-khach-san.md mục 8). Khách sạn tự huỷ đơn "không hoàn
-- tiền" thì kênh không còn nợ tiền đơn đó. NULL = chưa biết (đơn huỷ trước khi có cột này,
-- app bản cũ, đơn huỷ khi còn giữ chỗ): đối soát như trước.
-- ---------------------------------------------------------------------------
ALTER TABLE bookings
  ADD COLUMN cancelled_by text CHECK (cancelled_by IN ('guest', 'hotel')),
  ADD CONSTRAINT bookings_cancelled_by_status
    CHECK (cancelled_by IS NULL OR status = 'cancelled');

-- Chép nguyên view cũ, chỉ đổi nhánh huỷ theo `cancelled_by`.
CREATE OR REPLACE VIEW booking_settlement AS
WITH stays AS (
  SELECT booking_id,
    min(starts_at) AS first_start,
    max(COALESCE(checked_out_at, ends_at)) AS last_end,
    bool_or(status IN ('reserved', 'checked_in')) AS unfinished,
    bool_and(status = 'checked_out') AS all_stayed
  FROM booking_rooms GROUP BY booking_id
), paid AS (
  SELECT booking_id,
    COALESCE(sum(amount_vnd) FILTER (WHERE kind = 'booking'), 0)::bigint AS booking_vnd,
    COALESCE(sum(amount_vnd) FILTER (WHERE kind = 'extra'), 0)::bigint AS extra_vnd
  FROM payments GROUP BY booking_id
), facts AS (
  SELECT b.id AS booking_id, b.hotel_id, b.channel_code, b.external_code,
    b.commission_base_vnd,
    COALESCE(p.booking_vnd, 0) AS hotel_collected_vnd,
    COALESCE(p.extra_vnd, 0) AS extra_collected_vnd,
    -- Kỳ đối soát theo ngày ra. Khách không đến thì lấy giờ ra dự kiến.
    (s.last_end AT TIME ZONE h.timezone)::date AS settle_on,
    CASE
      WHEN b.status = 'held' THEN 'open'
      WHEN b.status = 'expired' OR b.confirmed_at IS NULL THEN 'not_counted'
      WHEN b.status = 'cancelled' THEN CASE
        WHEN b.non_refundable AND b.cancelled_by IS DISTINCT FROM 'hotel' THEN 'counted'
        -- Khách sạn huỷ và không giữ tiền: kênh không nợ. Còn giữ tiền thì đơn không hoàn tiền
        -- luôn cần xem, đơn thường xét theo hạn huỷ như trước.
        WHEN b.cancelled_by = 'hotel' AND COALESCE(p.booking_vnd, 0) = 0 THEN 'not_counted'
        WHEN NOT b.non_refundable
          AND b.cancelled_at <= s.first_start - make_interval(mins => b.free_cancel_minutes)
          THEN 'not_counted'
        -- Đơn trực tiếp chưa thu đồng nào thì không có gì để xét.
        WHEN b.channel_code IN ('direct', 'zalo', 'facebook')
          AND COALESCE(p.booking_vnd, 0) = 0 THEN 'not_counted'
        ELSE 'needs_review'
      END
      WHEN s.unfinished THEN 'open'
      WHEN b.non_refundable OR s.all_stayed THEN 'counted'
      ELSE 'needs_review'
    END AS rule_state
  FROM bookings b
  JOIN hotels h ON h.id = b.hotel_id
  LEFT JOIN stays s ON s.booking_id = b.id
  LEFT JOIN paid p ON p.booking_id = b.id
), decided AS (
  SELECT f.*,
    CASE WHEN rule_state = 'counted' AND (commission_base_vnd IS NULL OR settle_on IS NULL)
      THEN 'needs_review' ELSE rule_state END AS state
  FROM facts f
), charged AS (
  SELECT d.*,
    -- Làm tròn từng booking rồi mới cộng.
    round(d.commission_base_vnd * t.commission_bps / 10000.0)::bigint AS commission_vnd,
    CASE WHEN d.hotel_collected_vnd > 0 THEN t.service_fee_vnd ELSE 0 END AS service_fee_vnd
  FROM decided d
  LEFT JOIN LATERAL (
    SELECT * FROM channel_terms t
    WHERE t.hotel_id = d.hotel_id AND t.channel_code = d.channel_code
      AND t.effective_from <= d.settle_on
    ORDER BY t.effective_from DESC LIMIT 1
  ) t ON true
)
SELECT booking_id, hotel_id, channel_code, external_code, state, settle_on,
  commission_base_vnd, hotel_collected_vnd, extra_collected_vnd,
  CASE WHEN state = 'counted' THEN commission_vnd END AS commission_vnd,
  CASE WHEN state = 'counted' AND commission_vnd IS NOT NULL THEN service_fee_vnd END
    AS service_fee_vnd,
  -- Kênh còn phải trả khách sạn. Âm = khách sạn nợ kênh. NULL = chưa biết điều khoản.
  CASE WHEN state = 'counted' THEN
    commission_base_vnd - hotel_collected_vnd - commission_vnd - service_fee_vnd
  END AS channel_net_vnd,
  -- Giá trị (đã gồm thuế) để lên hoá đơn: theo booking, không theo từng lần nhận tiền.
  CASE WHEN state = 'counted' THEN commission_base_vnd + extra_collected_vnd END
    AS invoice_total_vnd
FROM charged;

-- Kỳ đã khoá: đổi bên huỷ cũng làm đổi số.
DROP TRIGGER bookings_settlement_lock_after ON bookings;
DROP TRIGGER bookings_settlement_lock_before ON bookings;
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
    OR OLD.cancelled_by IS DISTINCT FROM NEW.cancelled_by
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
    OR OLD.cancelled_by IS DISTINCT FROM NEW.cancelled_by
  )
  EXECUTE FUNCTION bookings_settlement_lock();

-- Down Migration

DROP TRIGGER bookings_settlement_lock_after ON bookings;
DROP TRIGGER bookings_settlement_lock_before ON bookings;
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
CREATE OR REPLACE VIEW booking_settlement AS
WITH stays AS (
  SELECT booking_id,
    min(starts_at) AS first_start,
    max(COALESCE(checked_out_at, ends_at)) AS last_end,
    bool_or(status IN ('reserved', 'checked_in')) AS unfinished,
    bool_and(status = 'checked_out') AS all_stayed
  FROM booking_rooms GROUP BY booking_id
), paid AS (
  SELECT booking_id,
    COALESCE(sum(amount_vnd) FILTER (WHERE kind = 'booking'), 0)::bigint AS booking_vnd,
    COALESCE(sum(amount_vnd) FILTER (WHERE kind = 'extra'), 0)::bigint AS extra_vnd
  FROM payments GROUP BY booking_id
), facts AS (
  SELECT b.id AS booking_id, b.hotel_id, b.channel_code, b.external_code,
    b.commission_base_vnd,
    COALESCE(p.booking_vnd, 0) AS hotel_collected_vnd,
    COALESCE(p.extra_vnd, 0) AS extra_collected_vnd,
    -- Kỳ đối soát theo ngày ra. Khách không đến thì lấy giờ ra dự kiến.
    (s.last_end AT TIME ZONE h.timezone)::date AS settle_on,
    CASE
      WHEN b.status = 'held' THEN 'open'
      WHEN b.status = 'expired' OR b.confirmed_at IS NULL THEN 'not_counted'
      WHEN b.status = 'cancelled' THEN CASE
        WHEN b.non_refundable THEN 'counted'
        WHEN b.cancelled_at <= s.first_start - make_interval(mins => b.free_cancel_minutes)
          THEN 'not_counted'
        -- Đơn trực tiếp chưa thu đồng nào thì không có gì để xét.
        WHEN b.channel_code IN ('direct', 'zalo', 'facebook')
          AND COALESCE(p.booking_vnd, 0) = 0 THEN 'not_counted'
        ELSE 'needs_review'
      END
      WHEN s.unfinished THEN 'open'
      WHEN b.non_refundable OR s.all_stayed THEN 'counted'
      ELSE 'needs_review'
    END AS rule_state
  FROM bookings b
  JOIN hotels h ON h.id = b.hotel_id
  LEFT JOIN stays s ON s.booking_id = b.id
  LEFT JOIN paid p ON p.booking_id = b.id
), decided AS (
  SELECT f.*,
    CASE WHEN rule_state = 'counted' AND (commission_base_vnd IS NULL OR settle_on IS NULL)
      THEN 'needs_review' ELSE rule_state END AS state
  FROM facts f
), charged AS (
  SELECT d.*,
    -- Làm tròn từng booking rồi mới cộng.
    round(d.commission_base_vnd * t.commission_bps / 10000.0)::bigint AS commission_vnd,
    CASE WHEN d.hotel_collected_vnd > 0 THEN t.service_fee_vnd ELSE 0 END AS service_fee_vnd
  FROM decided d
  LEFT JOIN LATERAL (
    SELECT * FROM channel_terms t
    WHERE t.hotel_id = d.hotel_id AND t.channel_code = d.channel_code
      AND t.effective_from <= d.settle_on
    ORDER BY t.effective_from DESC LIMIT 1
  ) t ON true
)
SELECT booking_id, hotel_id, channel_code, external_code, state, settle_on,
  commission_base_vnd, hotel_collected_vnd, extra_collected_vnd,
  CASE WHEN state = 'counted' THEN commission_vnd END AS commission_vnd,
  CASE WHEN state = 'counted' AND commission_vnd IS NOT NULL THEN service_fee_vnd END
    AS service_fee_vnd,
  -- Kênh còn phải trả khách sạn. Âm = khách sạn nợ kênh. NULL = chưa biết điều khoản.
  CASE WHEN state = 'counted' THEN
    commission_base_vnd - hotel_collected_vnd - commission_vnd - service_fee_vnd
  END AS channel_net_vnd,
  -- Giá trị (đã gồm thuế) để lên hoá đơn: theo booking, không theo từng lần nhận tiền.
  CASE WHEN state = 'counted' THEN commission_base_vnd + extra_collected_vnd END
    AS invoice_total_vnd
FROM charged;
ALTER TABLE bookings
  DROP CONSTRAINT bookings_cancelled_by_status,
  DROP COLUMN cancelled_by;
