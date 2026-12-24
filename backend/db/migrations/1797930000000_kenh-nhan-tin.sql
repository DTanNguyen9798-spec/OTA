-- Up Migration

-- ---------------------------------------------------------------------------
-- Kênh nhắn tin (khách nhắn, trả thẳng khách sạn) đối soát như Zalo, Facebook (chủ dự án
-- chốt 24/12/2026, docs/nghiep-vu-khach-san.md mục 3). Trước đây hai mã `zalo`, `facebook`
-- viết cứng trong view `booking_settlement` và code; nay đọc cờ `is_messaging` của kênh.
-- Chỉ `zalo`, `facebook` được đặt sẵn, kênh khác giữ như cũ: số đối soát hiện có không đổi.
-- Cờ chỉ đặt lúc tạo (câu 86): đổi sau sẽ làm đổi số của các kỳ đã đối soát.
-- ---------------------------------------------------------------------------
ALTER TABLE channels ADD COLUMN is_messaging boolean NOT NULL DEFAULT false;
-- Trước khi thay `channels_guard`: bản cũ chưa chặn cột này.
UPDATE channels SET is_messaging = true WHERE code IN ('zalo', 'facebook');

-- Như bản của 1797570000000, thêm chặn đổi `is_messaging`.
CREATE OR REPLACE FUNCTION channels_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'khong xoa kenh, hay tat kenh'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'channels_no_delete';
  END IF;
  IF NEW.code IS DISTINCT FROM OLD.code THEN
    RAISE EXCEPTION 'ma kenh khong doi duoc'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'channels_code_immutable';
  END IF;
  IF NEW.has_external_code IS DISTINCT FROM OLD.has_external_code THEN
    RAISE EXCEPTION 'kenh co ma don hay khong chi dat luc tao'
      USING ERRCODE = 'check_violation',
        CONSTRAINT = 'channels_external_code_immutable';
  END IF;
  IF NEW.is_messaging IS DISTINCT FROM OLD.is_messaging THEN
    RAISE EXCEPTION 'kenh nhan tin hay khong chi dat luc tao'
      USING ERRCODE = 'check_violation',
        CONSTRAINT = 'channels_messaging_immutable';
  END IF;
  IF NOT NEW.is_active AND NEW.code IN ('direct', 'walk_in') THEN
    RAISE EXCEPTION 'kenh he thong luon bat'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'channels_system_active';
  END IF;
  RETURN NEW;
END $$;

-- Chép view của 1797860000000, chỉ đổi hai điều kiện danh sách kênh sang `c.is_messaging`.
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
        -- Đơn trực tiếp hoặc kênh nhắn tin chưa thu đồng nào thì không có gì để xét, kể cả
        -- đơn không hoàn tiền (trừ khi có khoản thu thêm: người phải xem).
        WHEN (b.channel_code = 'direct' OR c.is_messaging)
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
      -- Khách kênh nhắn tin không đến, chưa thu đồng nào: không có doanh thu dù đã đánh dấu.
      -- Có phòng đã ở hoặc có khoản thu thêm thì người phải xem.
      WHEN b.non_refundable AND c.is_messaging
        AND COALESCE(p.booking_vnd, 0) = 0
        THEN CASE WHEN s.any_stayed OR COALESCE(p.extra_vnd, 0) > 0 THEN 'needs_review' ELSE 'not_counted' END
      WHEN b.non_refundable THEN 'counted'
      ELSE 'needs_review'
    END AS rule_state
  FROM bookings b
  JOIN hotels h ON h.id = b.hotel_id
  -- Khoá ngoại NOT NULL: JOIN không bớt dòng nào.
  JOIN channels c ON c.code = b.channel_code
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

-- View và trigger bản cũ trước, rồi mới bỏ cột view đang dùng.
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

CREATE OR REPLACE FUNCTION channels_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'khong xoa kenh, hay tat kenh'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'channels_no_delete';
  END IF;
  IF NEW.code IS DISTINCT FROM OLD.code THEN
    RAISE EXCEPTION 'ma kenh khong doi duoc'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'channels_code_immutable';
  END IF;
  IF NEW.has_external_code IS DISTINCT FROM OLD.has_external_code THEN
    RAISE EXCEPTION 'kenh co ma don hay khong chi dat luc tao'
      USING ERRCODE = 'check_violation',
        CONSTRAINT = 'channels_external_code_immutable';
  END IF;
  IF NOT NEW.is_active AND NEW.code IN ('direct', 'walk_in') THEN
    RAISE EXCEPTION 'kenh he thong luon bat'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'channels_system_active';
  END IF;
  RETURN NEW;
END $$;

ALTER TABLE channels DROP COLUMN is_messaging;
