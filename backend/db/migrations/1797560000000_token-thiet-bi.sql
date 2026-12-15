-- Up Migration

-- Token Firebase Cloud Messaging của máy lễ tân, để báo đơn mới khi app đang đóng.
-- Gắn với PHIÊN đăng nhập: đăng xuất, khoá tài khoản, đổi vai trò (thu hồi phiên) hay phiên hết
-- hạn là máy thôi nhận, không cần dọn tay. Một máy (token) chỉ thuộc một phiên; đăng nhập người
-- khác trên cùng máy thì dòng chuyển sang phiên mới.
-- Token không phải dữ liệu của khách, nhưng vẫn không ghi ra log.
CREATE TABLE device_tokens (
  token text PRIMARY KEY CHECK (char_length(token) BETWEEN 20 AND 4096),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  staff_id uuid NOT NULL,
  session_id uuid NOT NULL REFERENCES staff_sessions (id) ON DELETE CASCADE,
  platform text NOT NULL CHECK (platform IN ('android', 'ios', 'web')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (staff_id, hotel_id) REFERENCES staff (id, hotel_id)
);
CREATE INDEX device_tokens_hotel_idx ON device_tokens (hotel_id);
CREATE INDEX device_tokens_session_idx ON device_tokens (session_id);

-- Down Migration

DROP TABLE device_tokens;
