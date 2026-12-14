-- Up Migration

-- Báo lại bằng tin nhắn khi đơn chờ nhận quá 60 giây. Mặc định TẮT cho mọi khách sạn:
-- không có dòng hoặc enabled_at NULL là tắt. Bật bằng tay ở database (chưa có API).
CREATE TABLE hotel_alert_settings (
  hotel_id uuid PRIMARY KEY REFERENCES hotels (id),
  -- Chỉ báo lại cho đơn bắt đầu chờ sau thời điểm này, nên bật lên không nhắn cho đơn cũ.
  enabled_at timestamptz,
  -- Số tin tối đa mỗi ngày (theo múi giờ khách sạn). NULL = theo cấu hình máy chủ.
  daily_limit integer CHECK (daily_limit BETWEEN 0 AND 1000),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TRIGGER hotel_alert_settings_updated_at BEFORE UPDATE ON hotel_alert_settings
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Mỗi đơn, mỗi số nhận một dòng. UNIQUE (booking_id, contact_id) là chốt chặn gửi trùng.
-- RIÊNG TƯ: không lưu nội dung tin, số điện thoại hay phản hồi gốc của nhà cung cấp.
-- THỨ TỰ KHOÁ: bookings -> booking_acks -> alert_messages -> hotel_alert_settings.
CREATE TABLE alert_messages (
  -- Gửi kèm làm khoá chống trùng nếu nhà cung cấp hỗ trợ.
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL,
  booking_id uuid NOT NULL,
  contact_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'sending', 'accepted', 'failed', 'unknown', 'skipped')),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  -- Số lần bước chuẩn bị (trước khi gọi nhà cung cấp) lỗi. Quá ngưỡng thì failed.
  prepare_failures integer NOT NULL DEFAULT 0 CHECK (prepare_failures >= 0),
  available_at timestamptz NOT NULL DEFAULT now(),
  -- Lần gọi nhà cung cấp gần nhất. Dùng để phát hiện worker chết và đếm hạn mức ngày.
  sending_at timestamptz,
  finished_at timestamptz,
  provider text CHECK (provider ~ '^[a-z][a-z0-9_]*$'),
  provider_message_id text CHECK (char_length(provider_message_id) <= 200),
  error_code text CHECK (error_code ~ '^[a-z0-9_.:-]{1,64}$'),
  cost_vnd bigint CHECK (cost_vnd >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (booking_id, contact_id),
  FOREIGN KEY (booking_id, hotel_id) REFERENCES bookings (id, hotel_id),
  FOREIGN KEY (contact_id, hotel_id) REFERENCES alert_contacts (id, hotel_id),
  CONSTRAINT alert_messages_sent_fields CHECK (
    status IN ('pending', 'skipped') OR (sending_at IS NOT NULL AND attempts > 0)
    -- Chuẩn bị lỗi quá nhiều lần: chưa từng gọi nhà cung cấp.
    OR (status = 'failed' AND error_code = 'prepare_failed')
  ),
  CONSTRAINT alert_messages_finished_fields CHECK (
    (status IN ('pending', 'sending')) = (finished_at IS NULL)
  )
);
CREATE INDEX alert_messages_due_idx ON alert_messages (available_at) WHERE status = 'pending';
CREATE INDEX alert_messages_sending_idx ON alert_messages (sending_at) WHERE status = 'sending';
-- Đếm hạn mức ngày: tin đã gọi nhà cung cấp, kể cả chưa rõ kết quả.
CREATE INDEX alert_messages_quota_idx ON alert_messages (hotel_id, sending_at)
  WHERE status IN ('sending', 'accepted', 'unknown');

-- Chỉ đi tới: pending <-> sending (thử lại khi bị từ chối tạm thời), rồi kết thúc.
-- Đã kết thúc (nhất là unknown) thì không quay lại, để không bao giờ tự gửi lại.
CREATE FUNCTION alert_messages_check_transition() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.status NOT IN ('pending', 'sending')
     OR (OLD.status = 'pending' AND NEW.status NOT IN ('sending', 'skipped', 'failed')) THEN
    RAISE EXCEPTION 'Tin bao lai khong duoc chuyen tu % sang %', OLD.status, NEW.status
      USING ERRCODE = 'check_violation', CONSTRAINT = 'alert_messages_status_transition';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER alert_messages_status_transition BEFORE UPDATE OF status ON alert_messages
  FOR EACH ROW WHEN (OLD.status <> NEW.status)
  EXECUTE FUNCTION alert_messages_check_transition();

COMMENT ON COLUMN booking_acks.escalated_at IS
  'Worker đã xét báo lại cho đơn này (có thể không lập tin nào: tính năng tắt, quá giờ ra...).';

-- Down Migration

DROP TABLE alert_messages;
DROP FUNCTION alert_messages_check_transition();
DROP TABLE hotel_alert_settings;
COMMENT ON COLUMN booking_acks.escalated_at IS NULL;
