-- Up Migration

-- ---------------------------------------------------------------------------
-- Khách sạn huỷ mà còn giữ khoản thu thêm (docs/nghiep-vu-khach-san.md mục 3, câu 70): vẫn là
-- còn giữ tiền của khách, nên không tự ra `not_counted`. Đơn không hoàn tiền hoặc huỷ trễ thì
-- `needs_review`. Đơn direct, Zalo, Facebook vẫn theo nhánh riêng phía trên. Trước đây chỉ xét tiền đơn nên khoản này biến mất
-- khỏi báo cáo kênh. Chép nguyên view của 1797830000000, chỉ đổi một điều kiện.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW booking_settlement AS
WITH stays AS (
  SELECT booking_id,
    min(starts_at) AS first_start,
    max(COALESCE(checked_out_at, ends_at)) AS last_end,
    bool_or(status IN ('reserved', 'checked_in')) AS unfinished,
    bool_and(status = 'checked_out') AS all_stayed,
    bool_or(status = 'checked_out') AS any_stayed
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
        -- Đơn trực tiếp chưa thu đồng nào thì không có gì để xét, kể cả đơn không hoàn tiền
        -- (trừ khi có khoản thu thêm: người phải xem).
        WHEN b.channel_code IN ('direct', 'zalo', 'facebook')
          AND COALESCE(p.booking_vnd, 0) = 0
          THEN CASE WHEN b.non_refundable AND COALESCE(p.extra_vnd, 0) > 0
            THEN 'needs_review' ELSE 'not_counted' END
        WHEN b.non_refundable AND b.cancelled_by IS DISTINCT FROM 'hotel' THEN 'counted'
        -- Khách sạn huỷ và không giữ tiền: kênh không nợ. Còn giữ tiền thì đơn không hoàn tiền
        -- luôn cần xem, đơn thường xét theo hạn huỷ như trước.
        WHEN b.cancelled_by = 'hotel' AND COALESCE(p.booking_vnd, 0) = 0
          AND COALESCE(p.extra_vnd, 0) = 0 THEN 'not_counted'
        WHEN NOT b.non_refundable
          AND b.cancelled_at <= s.first_start - make_interval(mins => b.free_cancel_minutes)
          THEN 'not_counted'
        ELSE 'needs_review'
      END
      WHEN s.unfinished THEN 'open'
      WHEN s.all_stayed THEN 'counted'
      -- Khách nhắn tin không đến, chưa thu đồng nào: không có doanh thu dù đã đánh dấu.
      -- Có phòng đã ở hoặc có khoản thu thêm thì người phải xem.
      WHEN b.non_refundable AND b.channel_code IN ('zalo', 'facebook')
        AND COALESCE(p.booking_vnd, 0) = 0
        THEN CASE WHEN s.any_stayed OR COALESCE(p.extra_vnd, 0) > 0 THEN 'needs_review' ELSE 'not_counted' END
      WHEN b.non_refundable THEN 'counted'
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

-- Down Migration

CREATE OR REPLACE VIEW booking_settlement AS
WITH stays AS (
  SELECT booking_id,
    min(starts_at) AS first_start,
    max(COALESCE(checked_out_at, ends_at)) AS last_end,
    bool_or(status IN ('reserved', 'checked_in')) AS unfinished,
    bool_and(status = 'checked_out') AS all_stayed,
    bool_or(status = 'checked_out') AS any_stayed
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
        -- Đơn trực tiếp chưa thu đồng nào thì không có gì để xét, kể cả đơn không hoàn tiền
        -- (trừ khi có khoản thu thêm: người phải xem).
        WHEN b.channel_code IN ('direct', 'zalo', 'facebook')
          AND COALESCE(p.booking_vnd, 0) = 0
          THEN CASE WHEN b.non_refundable AND COALESCE(p.extra_vnd, 0) > 0
            THEN 'needs_review' ELSE 'not_counted' END
        WHEN b.non_refundable AND b.cancelled_by IS DISTINCT FROM 'hotel' THEN 'counted'
        -- Khách sạn huỷ và không giữ tiền: kênh không nợ. Còn giữ tiền thì đơn không hoàn tiền
        -- luôn cần xem, đơn thường xét theo hạn huỷ như trước.
        WHEN b.cancelled_by = 'hotel' AND COALESCE(p.booking_vnd, 0) = 0 THEN 'not_counted'
        WHEN NOT b.non_refundable
          AND b.cancelled_at <= s.first_start - make_interval(mins => b.free_cancel_minutes)
          THEN 'not_counted'
        ELSE 'needs_review'
      END
      WHEN s.unfinished THEN 'open'
      WHEN s.all_stayed THEN 'counted'
      -- Khách nhắn tin không đến, chưa thu đồng nào: không có doanh thu dù đã đánh dấu.
      -- Có phòng đã ở hoặc có khoản thu thêm thì người phải xem.
      WHEN b.non_refundable AND b.channel_code IN ('zalo', 'facebook')
        AND COALESCE(p.booking_vnd, 0) = 0
        THEN CASE WHEN s.any_stayed OR COALESCE(p.extra_vnd, 0) > 0 THEN 'needs_review' ELSE 'not_counted' END
      WHEN b.non_refundable THEN 'counted'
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
