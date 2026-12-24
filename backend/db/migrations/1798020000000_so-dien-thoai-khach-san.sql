-- Up Migration

-- Số điện thoại công khai của khách sạn: app Khách hiện nút Gọi. null = chưa nhập.
-- Dạng chuẩn hoá (chỉ chữ số): di động 10 số, máy bàn 02 và 11 số, tổng đài 1800/1900 có 8 hoặc 10 số.
ALTER TABLE hotels
  ADD COLUMN phone text
    CONSTRAINT hotels_phone_format CHECK (
      phone ~ '^(0[35789][0-9]{8}|02[0-9]{9}|1[89]00[0-9]{4}([0-9]{2})?)$'
    );

-- Down Migration

ALTER TABLE hotels DROP COLUMN phone;
