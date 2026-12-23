-- Up Migration

-- ---------------------------------------------------------------------------
-- unreadable: máy chủ thư nhiều lần không trả về thư này nên bên đọc bỏ qua để đọc thư sau.
-- Dòng giữ chỗ để có người mở hộp thư xem: không có người gửi, message_id là băm của UID,
-- received_at là lúc bỏ qua (thư về trước giờ đó). hotel_id NULL nên quản trị hệ thống xử lý.
-- ---------------------------------------------------------------------------
ALTER TABLE inbound_emails
  DROP CONSTRAINT inbound_emails_reason_check,
  ADD CONSTRAINT inbound_emails_reason_check CHECK (reason IN
    ('not_parsed', 'no_hotel_code', 'unknown_hotel_code', 'ambiguous_hotel_code', 'unreadable'));

-- Down Migration

-- Giữ dòng lại, đổi sang lý do cũ gần nhất: xoá đi thì không ai biết còn thư chưa đọc.
UPDATE inbound_emails SET reason = 'no_hotel_code' WHERE reason = 'unreadable';
ALTER TABLE inbound_emails
  DROP CONSTRAINT inbound_emails_reason_check,
  ADD CONSTRAINT inbound_emails_reason_check CHECK (reason IN
    ('not_parsed', 'no_hotel_code', 'unknown_hotel_code', 'ambiguous_hotel_code'));
