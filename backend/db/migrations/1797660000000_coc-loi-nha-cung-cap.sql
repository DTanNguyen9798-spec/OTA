-- Up Migration

-- ---------------------------------------------------------------------------
-- Nhà cung cấp cọc/OTP lỗi tạm (503, mạng, timeout) không tính vào số lần thử của máy
-- (backend/src/booking/guest-verification.ts): lần thử đã giữ trước khi gọi được trả lại.
-- Chống cố tình gây lỗi để thử vô hạn: đếm riêng số lần lỗi trong cùng cửa sổ, quá trần
-- `GUEST_VERIFICATION_MAX_PROVIDER_ERRORS` thì lỗi lại tính như một lần thử.
-- ---------------------------------------------------------------------------
ALTER TABLE guest_verification_attempts
  ADD COLUMN provider_errors integer NOT NULL DEFAULT 0
    CONSTRAINT guest_verification_attempts_errors_nonnegative
    CHECK (provider_errors >= 0);

-- Trả lại lần thử có thể đưa số lần về 0 (lần thử duy nhất trong cửa sổ bị lỗi).
ALTER TABLE guest_verification_attempts
  DROP CONSTRAINT guest_verification_attempts_positive;
ALTER TABLE guest_verification_attempts
  ADD CONSTRAINT guest_verification_attempts_nonnegative CHECK (attempts >= 0);

-- Down Migration

UPDATE guest_verification_attempts SET attempts = 1 WHERE attempts = 0;
ALTER TABLE guest_verification_attempts
  DROP CONSTRAINT guest_verification_attempts_nonnegative;
ALTER TABLE guest_verification_attempts
  ADD CONSTRAINT guest_verification_attempts_positive CHECK (attempts > 0);
ALTER TABLE guest_verification_attempts DROP COLUMN provider_errors;
