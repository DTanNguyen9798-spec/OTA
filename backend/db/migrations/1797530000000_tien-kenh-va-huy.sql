-- Up Migration

-- ---------------------------------------------------------------------------
-- Điều khoản của từng kênh, theo khách sạn và ngày hiệu lực
-- ---------------------------------------------------------------------------
-- NULL = chưa biết, chờ chủ dự án xác nhận. Không điền số đoán.
CREATE TABLE channel_terms (
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  channel_code text NOT NULL REFERENCES channels (code),
  effective_from date NOT NULL,
  -- 1620 = 16,2%.
  commission_bps integer CHECK (commission_bps BETWEEN 0 AND 10000),
  -- Phí mỗi booking, chỉ tính khi khách trả tiền tại khách sạn.
  service_fee_vnd bigint CHECK (service_fee_vnd >= 0),
  settlement_cycle text CHECK (settlement_cycle IN ('semi_monthly', 'monthly')),
  -- Huỷ miễn phí tới trước giờ vào bao nhiêu phút. 0 = tới đúng giờ vào.
  free_cancel_minutes integer CHECK (free_cancel_minutes >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (hotel_id, channel_code, effective_from)
);

-- ---------------------------------------------------------------------------
-- Tiền, chính sách huỷ và tên khách trên booking
-- ---------------------------------------------------------------------------
ALTER TABLE bookings
  -- Giá thật, KHÔNG phải giá gạch ảo của kênh. Ba số này NULL = chưa biết.
  ADD COLUMN list_price_vnd bigint CHECK (list_price_vnd >= 0),
  ADD COLUMN hotel_discount_vnd bigint CHECK (hotel_discount_vnd >= 0),
  ADD COLUMN channel_discount_vnd bigint CHECK (channel_discount_vnd >= 0),
  ADD COLUMN guest_total_vnd bigint GENERATED ALWAYS AS
    (list_price_vnd - hotel_discount_vnd - channel_discount_vnd) STORED,
  -- Gốc tính hoa hồng và VAT = khách trả + kênh bù.
  ADD COLUMN commission_base_vnd bigint GENERATED ALWAYS AS
    (list_price_vnd - hotel_discount_vnd) STORED,
  ADD COLUMN non_refundable boolean NOT NULL DEFAULT false,
  -- Chụp từ channel_terms lúc tạo: đổi điều khoản không làm dịch booking cũ.
  ADD COLUMN free_cancel_minutes integer CHECK (free_cancel_minutes >= 0),
  -- confirmed_at đã có từ đơn của app (don-cua-khach), giờ ghi cho mọi đơn.
  ADD COLUMN cancelled_at timestamptz,
  ADD COLUMN guest_full_name text CHECK (btrim(guest_full_name) <> ''),
  ADD CONSTRAINT bookings_discount_within_price
    CHECK (hotel_discount_vnd + channel_discount_vnd <= list_price_vnd);

COMMENT ON COLUMN bookings.guest_nickname IS
  'Biệt danh, ưu tiên hiển thị. Không có thì hiển thị họ tên.';
COMMENT ON COLUMN bookings.confirmed_at IS
  'Lúc xác nhận, mọi kênh. Đơn từ app do bookings_set_guest_fields ghi trước, bookings_stamp giữ nguyên.';
COMMENT ON COLUMN bookings.guest_full_name IS
  'Họ tên đầy đủ, lưu chữ thường để lễ tân và quản lý kiểm tra, sửa được. Không ghi vào log, thông báo.';

-- Tên hiển thị dạng so sánh được: bỏ hoa thường, khoảng trắng thừa. NULL = không có tên.
CREATE FUNCTION guest_key(nickname text, full_name text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(lower(regexp_replace(btrim(normalize(
    COALESCE(NULLIF(btrim(nickname), ''), full_name), NFC)), '\s+', ' ', 'g')), '')
$$;

-- Cùng lý do với biệt danh: dùng trigger để lỗi không mang theo số vừa gõ.
CREATE FUNCTION bookings_check_full_name() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.guest_full_name ~ '([0-9][ .-]?){9,}' THEN
    RAISE EXCEPTION 'booking: ho ten khong duoc chua so dien thoai'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'bookings_full_name_no_phone';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER bookings_full_name_no_phone BEFORE INSERT OR UPDATE OF guest_full_name ON bookings
  FOR EACH ROW EXECUTE FUNCTION bookings_check_full_name();
COMMENT ON COLUMN booking_rooms.price_vnd IS
  'Giá phân bổ cho từng phòng, chỉ để tham khảo. Đối soát dùng số tiền ở bookings.';

-- Booking cũ: chỉ điền được mốc gần đúng.
UPDATE bookings SET confirmed_at = created_at WHERE status = 'confirmed' AND confirmed_at IS NULL;
UPDATE bookings SET cancelled_at = updated_at WHERE status = 'cancelled';

-- Tên trigger xếp sau bookings_set_guest_fields nên chạy sau: đơn từ app đã có confirmed_at.
CREATE FUNCTION bookings_stamp() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' AND NEW.free_cancel_minutes IS NULL THEN
    SELECT t.free_cancel_minutes INTO NEW.free_cancel_minutes
    FROM channel_terms t JOIN hotels h ON h.id = t.hotel_id
    WHERE t.hotel_id = NEW.hotel_id AND t.channel_code = NEW.channel_code
      AND t.effective_from <= (now() AT TIME ZONE h.timezone)::date
    ORDER BY t.effective_from DESC LIMIT 1;
  END IF;
  IF NEW.status = 'confirmed' THEN
    NEW.confirmed_at := COALESCE(NEW.confirmed_at, now());
  ELSIF NEW.status = 'cancelled' THEN
    -- Đơn từ kênh có thể ghi sẵn giờ khách huỷ thật.
    NEW.cancelled_at := COALESCE(NEW.cancelled_at, now());
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER bookings_stamp BEFORE INSERT OR UPDATE OF status ON bookings
  FOR EACH ROW EXECUTE FUNCTION bookings_stamp();

-- ---------------------------------------------------------------------------
-- Khoản tiền khách sạn thu trực tiếp. Chỉ thêm, không sửa, không xoá.
-- Phần kênh thu hộ không ghi ở đây: nó được suy ra trong booking_settlement.
-- ---------------------------------------------------------------------------
CREATE TABLE payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  booking_id uuid NOT NULL,
  -- 'booking': tiền của đơn. 'extra': thu thêm tại quầy (ở quá giờ, phụ thu),
  -- không thuộc đơn của kênh nên không tính hoa hồng.
  kind text NOT NULL CHECK (kind IN ('booking', 'extra')),
  method text NOT NULL CHECK (method IN ('banking', 'cash')),
  -- Số âm là hoàn hoặc sửa, phải trỏ về khoản gốc.
  amount_vnd bigint NOT NULL CHECK (amount_vnd <> 0),
  corrects_id uuid,
  -- Mã do nơi gọi sinh: bấm hai lần không ghi trùng.
  request_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (hotel_id, request_id),
  UNIQUE (id, booking_id, kind),
  FOREIGN KEY (booking_id, hotel_id) REFERENCES bookings (id, hotel_id),
  FOREIGN KEY (corrects_id, booking_id, kind) REFERENCES payments (id, booking_id, kind),
  CHECK ((amount_vnd < 0) = (corrects_id IS NOT NULL))
);
CREATE INDEX payments_booking_idx ON payments (booking_id);
CREATE INDEX payments_corrects_idx ON payments (corrects_id) WHERE corrects_id IS NOT NULL;

CREATE FUNCTION payments_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'khoan thu: chi duoc them, hay ghi but toan dieu chinh'
    USING ERRCODE = 'check_violation', CONSTRAINT = 'payments_append_only';
END $$;

CREATE TRIGGER payments_append_only BEFORE UPDATE OR DELETE ON payments
  FOR EACH ROW EXECUTE FUNCTION payments_append_only();

CREATE FUNCTION payments_check_correction() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  original bigint;
  corrected bigint;
BEGIN
  -- Khoá khoản gốc để hai lần hoàn đồng thời không vượt số đã thu.
  SELECT amount_vnd INTO original FROM payments WHERE id = NEW.corrects_id FOR UPDATE;
  SELECT COALESCE(sum(amount_vnd), 0) INTO corrected
    FROM payments WHERE corrects_id = NEW.corrects_id;
  IF original < 0 OR original + corrected + NEW.amount_vnd < 0 THEN
    RAISE EXCEPTION 'khoan thu: dieu chinh vuot qua so da thu'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'payments_over_corrected';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER payments_check_correction BEFORE INSERT ON payments
  FOR EACH ROW WHEN (NEW.corrects_id IS NOT NULL)
  EXECUTE FUNCTION payments_check_correction();

-- ---------------------------------------------------------------------------
-- Đối soát từng booking. state:
--   open         chưa kết thúc
--   counted      tính doanh thu (đã ở, hoặc không hoàn tiền)
--   not_counted  huỷ đúng hạn hoặc chưa từng xác nhận
--   needs_review chưa có quy tắc hoặc thiếu giá: người phải quyết, không tự đoán
-- ---------------------------------------------------------------------------
CREATE VIEW booking_settlement AS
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

-- Down Migration

DROP VIEW booking_settlement;
DROP TABLE payments;
DROP FUNCTION payments_check_correction();
DROP FUNCTION payments_append_only();
DROP TRIGGER bookings_full_name_no_phone ON bookings;
DROP FUNCTION bookings_check_full_name();
DROP FUNCTION guest_key(text, text);
DROP TRIGGER bookings_stamp ON bookings;
DROP FUNCTION bookings_stamp();
COMMENT ON COLUMN booking_rooms.price_vnd IS NULL;
COMMENT ON COLUMN bookings.confirmed_at IS NULL;
-- Trả confirmed_at về như cũ: chỉ đơn từ app mới có.
UPDATE bookings SET confirmed_at = NULL WHERE device_hash IS NULL;
COMMENT ON COLUMN bookings.guest_nickname IS
  'Chỉ biệt danh. Họ tên, điện thoại, giấy tờ nằm ở hồ sơ lưu trú mã hoá riêng.';
ALTER TABLE bookings
  DROP CONSTRAINT bookings_discount_within_price,
  DROP COLUMN guest_total_vnd,
  DROP COLUMN commission_base_vnd,
  DROP COLUMN list_price_vnd,
  DROP COLUMN hotel_discount_vnd,
  DROP COLUMN channel_discount_vnd,
  DROP COLUMN non_refundable,
  DROP COLUMN free_cancel_minutes,
  DROP COLUMN cancelled_at,
  DROP COLUMN guest_full_name;
DROP TABLE channel_terms;
