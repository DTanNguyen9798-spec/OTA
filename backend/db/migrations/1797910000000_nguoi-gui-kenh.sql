-- Up Migration

-- ---------------------------------------------------------------------------
-- Địa chỉ email mà kênh dùng để gửi booking (docs/thiet-ke-nhan-don-email.md mục 3 và 4).
-- Quản trị hệ thống khai theo kênh, dùng chung cho mọi khách sạn. Mới chỉ là chỗ khai:
-- chưa có code nào đọc bảng này để lọc thư.
-- Không xoá dòng: khai sai thì tắt, để còn biết trước đây từng tin địa chỉ nào.
-- ---------------------------------------------------------------------------
CREATE TABLE channel_senders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  channel_code text NOT NULL REFERENCES channels (code),
  -- Chữ thường. Bên đọc thư phải đưa `From` về chữ thường trước khi so.
  address text NOT NULL,
  -- Tên miền phải có `dkim=pass`. Chữ thường, tên miền có dấu ghi dạng punycode.
  dkim_domain text NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  -- Theo cặp, không chỉ theo địa chỉ: một bên trung gian (ezCloud) gửi thư cho nhiều kênh.
  CONSTRAINT channel_senders_address_key UNIQUE (channel_code, address),
  -- Regex của PostgreSQL chỉ lặp được tối đa 255 lần, nên độ dài kiểm riêng.
  CONSTRAINT channel_senders_address_valid CHECK (
    char_length(address) <= 254
    AND address ~ '^[a-z0-9.!#$%&''*+/=?^_`{|}~-]{1,64}@([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])$'
  ),
  CONSTRAINT channel_senders_dkim_domain_valid CHECK (
    char_length(dkim_domain) <= 253
    AND dkim_domain ~ '^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])$'
  )
);

CREATE TRIGGER channel_senders_updated_at BEFORE UPDATE ON channel_senders
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Down Migration

DROP TABLE channel_senders;
