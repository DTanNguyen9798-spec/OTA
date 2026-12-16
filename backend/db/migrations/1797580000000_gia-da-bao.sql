-- Up Migration

-- Giá đã báo cho khách trên app Khách, chụp lúc giữ chỗ từ room_type_rates (room-rate.ts).
-- Xác nhận giữ nguyên số này, đổi bảng giá sau đó không làm dịch đơn.
-- NULL = không có giá báo: hạng chưa có giá lúc giữ, đơn từ kênh, đơn tại quầy, đơn cũ.
-- Chỉ để hiện, KHÔNG phải giá thật (bookings.list_price_vnd) và không dùng đối soát.
-- Chưa gồm: giá cuối tuần, lễ, phụ thu quá giờ, tiền gia hạn (chưa chốt).
ALTER TABLE bookings
  ADD COLUMN quoted_price_vnd bigint CHECK (quoted_price_vnd >= 0);

COMMENT ON COLUMN bookings.quoted_price_vnd IS
  'Giá đã báo cho khách trên app lúc giữ chỗ. Chỉ để hiện, đối soát dùng list_price_vnd.';

-- Down Migration

ALTER TABLE bookings DROP COLUMN quoted_price_vnd;
