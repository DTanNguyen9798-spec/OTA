-- Up Migration

-- ---------------------------------------------------------------------------
-- Nội dung thư gốc (docs/thiet-ke-nhan-don-email.md mục 4). Có tên thật, số điện thoại khách:
-- tách khỏi `inbound_emails` để câu đọc hàng chờ không bao giờ chạm vào, không ghi log.
-- Tự xoá sau 30 ngày (chủ dự án chốt 24/12/2026); dòng `inbound_emails` thì giữ lại.
-- ---------------------------------------------------------------------------
CREATE TABLE inbound_email_raw (
  email_id uuid PRIMARY KEY REFERENCES inbound_emails (id) ON DELETE CASCADE,
  -- Byte nguyên của thư: thư có thể không phải UTF-8. Bên đọc chỉ lấy tối đa 256 KB đầu.
  content bytea NOT NULL
    CONSTRAINT inbound_email_raw_size CHECK (octet_length(content) BETWEEN 1 AND 262144),
  raw_expires_at timestamptz NOT NULL
    -- Không ai đặt hạn dài hơn 30 ngày được.
    CONSTRAINT inbound_email_raw_max_age CHECK (raw_expires_at <= now() + interval '30 days')
);
CREATE INDEX inbound_email_raw_expires_idx ON inbound_email_raw (raw_expires_at);

-- Down Migration

DROP TABLE inbound_email_raw;
