-- Up Migration

-- ---------------------------------------------------------------------------
-- Hồ sơ khách để khai lưu trú (docs/nghiep-vu-khach-san.md mục 5, mục 9 bước 3).
-- Khai theo từng người: mỗi dòng là một người, gắn với một lượt ở (`booking_rooms`).
-- Phòng, giờ vào/ra lấy từ lượt ở, không chép vào đây.
--
-- Lưu CHỮ THƯỜNG, không mã hoá (chủ dự án chốt 15/12/2026: cần xem và sửa thẳng trong
-- database). Bảo vệ bằng phân quyền (mục 11) và giới hạn người vào database.
-- Mỗi lần xem qua API ghi `stay_guest.viewed` vào `audit_log` (không kèm dữ liệu khách).
--
-- Mọi trường được bỏ trống (NULL): lễ tân nhập dần. Chuỗi rỗng không lưu, dùng NULL.
-- Thời hạn lưu: CHƯA CHỐT (mục 5 chỉ nói "có thời hạn lưu"). Chưa có xoá tự động.
-- Chưa có: bản chụp và hash từng lần khai (`stay_declarations`), trạng thái khai, gửi đi.
-- ---------------------------------------------------------------------------

-- Để khoá ngoại theo cặp (lượt ở, khách sạn): hồ sơ không gắn nhầm sang khách sạn khác.
ALTER TABLE booking_rooms
  ADD CONSTRAINT booking_rooms_id_hotel_key UNIQUE (id, hotel_id);

CREATE TABLE stay_guests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  booking_room_id uuid NOT NULL,
  full_name text
    CHECK (btrim(full_name) = full_name AND full_name <> '' AND char_length(full_name) <= 100),
  -- Trần dưới chống gõ nhầm năm; không ở tương lai kiểm ở API (CHECK không dùng now()).
  birth_date date CHECK (birth_date >= DATE '1900-01-01'),
  gender text CHECK (gender IN ('male', 'female')),
  document_type text CHECK (document_type IN ('cccd', 'passport', 'other')),
  document_number text CHECK (document_number ~ '^[A-Z0-9]{1,20}$'),
  -- Mã ISO 3166-1 hai chữ cái, vd VN.
  nationality text CHECK (nationality ~ '^[A-Z]{2}$'),
  address text
    CHECK (btrim(address) = address AND address <> '' AND char_length(address) <= 255),
  phone text CHECK (phone ~ '^\+?[0-9 .-]{6,20}$'),
  created_by uuid NOT NULL,
  updated_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),

  FOREIGN KEY (booking_room_id, hotel_id) REFERENCES booking_rooms (id, hotel_id),
  FOREIGN KEY (created_by, hotel_id) REFERENCES staff (id, hotel_id),
  FOREIGN KEY (updated_by, hotel_id) REFERENCES staff (id, hotel_id)
);
COMMENT ON TABLE stay_guests IS
  'Hồ sơ khai lưu trú, chữ thường. Thời hạn lưu chưa chốt. Không đưa vào log, URL, nhật ký.';
CREATE INDEX stay_guests_booking_room_idx ON stay_guests (booking_room_id, created_at);

CREATE TRIGGER stay_guests_updated_at BEFORE UPDATE ON stay_guests
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Down Migration

DROP TABLE stay_guests;
ALTER TABLE booking_rooms DROP CONSTRAINT booking_rooms_id_hotel_key;
