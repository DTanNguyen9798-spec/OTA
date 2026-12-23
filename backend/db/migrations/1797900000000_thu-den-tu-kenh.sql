-- Up Migration

-- ---------------------------------------------------------------------------
-- Thư của kênh gửi về hộp thư hệ thống (docs/thiet-ke-nhan-don-email.md, lát 2). Mọi thư
-- vào "cần xem tay": không tạo đơn, không giữ phòng. Không lưu tiêu đề và nội dung thư (có
-- thể có tên, số điện thoại khách); người xem tìm lại thư trong hộp thư bằng message_id.
-- ---------------------------------------------------------------------------

-- Đọc tới đâu của từng hộp thư.
CREATE TABLE inbound_mailboxes (
  -- SHA-256 của địa chỉ và tên hộp. Đổi tài khoản thì đọc lại từ đầu: UIDVALIDITY của hai
  -- tài khoản có thể trùng nhau.
  account_key text PRIMARY KEY CHECK (account_key ~ '^[0-9a-f]{64}$'),
  -- NULL = chưa đọc lần nào. Máy chủ thư đổi số này thì UID cũ hết nghĩa.
  uid_validity bigint CHECK (uid_validity > 0),
  last_uid bigint NOT NULL DEFAULT 0 CHECK (last_uid >= 0),
  -- Nhiều máy chủ cùng chạy: ai dời được mốc này thì đọc lượt đó.
  next_poll_at timestamptz NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (uid_validity IS NOT NULL OR last_uid = 0)
);

CREATE TABLE inbound_emails (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  -- NULL = không nhận ra khách sạn: quản trị hệ thống xử lý.
  hotel_id uuid REFERENCES hotels (id),
  -- Regex của PostgreSQL chỉ lặp được tối đa 255 lần, nên độ dài kiểm riêng.
  message_id text NOT NULL
    CHECK (message_id ~ '^[!-~]+$' AND char_length(message_id) <= 500),
  uid_validity bigint NOT NULL CHECK (uid_validity > 0),
  uid bigint NOT NULL CHECK (uid > 0),
  received_at timestamptz NOT NULL,
  -- Dữ liệu cá nhân: chỉ trả cho người có quyền xem hàng chờ, không ghi log. NULL = không đọc được.
  sender text CHECK (sender ~ '^[!-~]{3,254}$'),
  status text NOT NULL DEFAULT 'needs_manual' CHECK (status IN ('needs_manual', 'handled')),
  -- not_parsed: nhận ra khách sạn, chưa có bộ tách nội dung.
  reason text NOT NULL CHECK (reason IN
    ('not_parsed', 'no_hotel_code', 'unknown_hotel_code', 'ambiguous_hotel_code')),
  handled_at timestamptz,
  handled_by_staff uuid,
  handled_by_admin uuid REFERENCES platform_admins (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  -- Cùng một thư gửi cho hai khách sạn là hai dòng: chỉ chặn theo message_id thì khách sạn
  -- thứ hai mất thư mà không ai biết.
  CONSTRAINT inbound_emails_message_key UNIQUE NULLS NOT DISTINCT (message_id, hotel_id),
  CONSTRAINT inbound_emails_handled_by_staff_fkey
    FOREIGN KEY (handled_by_staff, hotel_id) REFERENCES staff (id, hotel_id),
  CONSTRAINT inbound_emails_reason_hotel CHECK ((hotel_id IS NOT NULL) = (reason = 'not_parsed')),
  -- Thư của khách sạn do nhân viên khách sạn đó xử lý, thư không khớp do quản trị hệ thống.
  CONSTRAINT inbound_emails_handled CHECK (
    CASE WHEN status = 'handled' THEN
      handled_at IS NOT NULL
      AND (handled_by_staff IS NOT NULL) = (hotel_id IS NOT NULL)
      AND (handled_by_admin IS NOT NULL) = (hotel_id IS NULL)
    ELSE
      handled_at IS NULL AND handled_by_staff IS NULL AND handled_by_admin IS NULL
    END)
);
CREATE INDEX inbound_emails_queue_idx ON inbound_emails (hotel_id, status, received_at);

-- Down Migration

DROP TABLE inbound_emails;
DROP TABLE inbound_mailboxes;
