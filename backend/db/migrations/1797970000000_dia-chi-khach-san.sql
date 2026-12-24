-- Up Migration

-- Địa chỉ khách sạn: app Khách hiện cho khách và mở chỉ đường. null = chưa nhập.
ALTER TABLE hotels
  ADD COLUMN address text
    CONSTRAINT hotels_address_length CHECK (char_length(address) BETWEEN 1 AND 300);

-- Down Migration

ALTER TABLE hotels DROP COLUMN address;
