-- Up Migration

-- ---------------------------------------------------------------------------
-- Cọc/OTP cho máy bị chặn vì không đến (backend/src/booking/guest-verification.ts).
-- Chuẩn bị trước khi cắm nhà cung cấp thật: kiểm bằng chứng với bên ngoài TRƯỚC khi mở
-- transaction giữ chỗ, rồi tiêu bằng chứng trong cùng transaction tạo chỗ giữ.
-- ---------------------------------------------------------------------------

-- Bằng chứng đã tiêu: mỗi bằng chứng (theo mã tham chiếu nhà cung cấp trả về) chỉ gắn
-- với MỘT chỗ giữ, không dùng lại cho chỗ khác. Chỉ lưu bản băm SHA-256 của mã tham
-- chiếu, không lưu mã OTP hay mã giao dịch gốc. Không có mã máy: lấy qua booking.
CREATE TABLE guest_verifications (
  provider text NOT NULL CONSTRAINT guest_verifications_provider_length
    CHECK (char_length(provider) BETWEEN 1 AND 32),
  reference_hash bytea NOT NULL CONSTRAINT guest_verifications_reference_length
    CHECK (octet_length(reference_hash) = 32),
  -- Không xoá theo booking: dấu vết cọc đã dùng không được tự mất.
  booking_id uuid NOT NULL REFERENCES bookings (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (provider, reference_hash)
);
CREATE INDEX guest_verifications_booking_idx ON guest_verifications (booking_id);

-- Đếm số lần thử bằng chứng theo máy, cửa sổ cố định: mỗi máy một dòng. Hết cửa sổ thì
-- lần thử kế tiếp mở cửa sổ mới. Chỉ có bản băm mã máy.
CREATE TABLE guest_verification_attempts (
  device_hash bytea PRIMARY KEY
    CONSTRAINT guest_verification_attempts_device_length
    CHECK (octet_length(device_hash) = 32),
  window_start timestamptz NOT NULL,
  attempts integer NOT NULL CONSTRAINT guest_verification_attempts_positive
    CHECK (attempts > 0)
);

-- Down Migration

DROP TABLE guest_verification_attempts;
DROP TABLE guest_verifications;
