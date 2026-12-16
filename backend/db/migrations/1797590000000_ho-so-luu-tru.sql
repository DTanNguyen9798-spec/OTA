-- Up Migration

-- ---------------------------------------------------------------------------
-- Hồ sơ khách để khai lưu trú (docs/nghiep-vu-khach-san.md mục 5, mục 9 bước 3).
-- Khai theo từng người: mỗi dòng là một người, gắn với một lượt ở (`booking_rooms`).
-- Phòng, giờ vào/ra lấy từ lượt ở, không chép vào đây.
--
-- Toàn bộ hồ sơ (họ tên, ngày sinh, giới tính, loại và số giấy tờ, quốc tịch, địa chỉ,
-- điện thoại) nằm trong MỘT bản mã AES-256-GCM (`backend/src/crypto/field-crypto.ts`),
-- gắn với khách sạn và id dòng. Database không giữ chữ thường của hồ sơ.
-- Mỗi lần xem ghi `stay_guest.viewed` vào `audit_log` (không kèm dữ liệu khách).
--
-- Thời hạn lưu: CHƯA CHỐT (mục 5 chỉ nói "có thời hạn lưu"). Chưa có xoá tự động.
-- Chưa có: bản chụp và hash từng lần khai (`stay_declarations`), trạng thái khai, gửi đi.
-- ---------------------------------------------------------------------------

-- Để khoá ngoại theo cặp (lượt ở, khách sạn): hồ sơ không gắn nhầm sang khách sạn khác.
ALTER TABLE booking_rooms
  ADD CONSTRAINT booking_rooms_id_hotel_key UNIQUE (id, hotel_id);

CREATE TABLE stay_guests (
  id uuid PRIMARY KEY,
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  booking_room_id uuid NOT NULL,
  -- `v<phiên bản khoá>.<base64url>`; ngữ cảnh mã hoá: `stay_guests.profile:<khách sạn>:<id>`.
  profile_encrypted text NOT NULL
    CHECK (profile_encrypted ~ '^v[0-9]{1,5}\.[A-Za-z0-9_-]+$'),
  -- Tên các trường còn trống (không phải dữ liệu khách), để liệt kê mà không cần giải mã.
  missing_fields text[] NOT NULL DEFAULT '{}',
  created_by uuid NOT NULL,
  updated_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),

  FOREIGN KEY (booking_room_id, hotel_id) REFERENCES booking_rooms (id, hotel_id),
  FOREIGN KEY (created_by, hotel_id) REFERENCES staff (id, hotel_id),
  FOREIGN KEY (updated_by, hotel_id) REFERENCES staff (id, hotel_id)
);
COMMENT ON TABLE stay_guests IS
  'Hồ sơ khai lưu trú, mã hoá. Thời hạn lưu chưa chốt. Không đưa vào log, URL, nhật ký.';
CREATE INDEX stay_guests_booking_room_idx ON stay_guests (booking_room_id, created_at);

CREATE TRIGGER stay_guests_updated_at BEFORE UPDATE ON stay_guests
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Down Migration

DROP TABLE stay_guests;
ALTER TABLE booking_rooms DROP CONSTRAINT booking_rooms_id_hotel_key;
