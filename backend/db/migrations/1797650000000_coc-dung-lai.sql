-- Up Migration

-- ---------------------------------------------------------------------------
-- Dùng lại cọc đã kiểm cho chỗ giữ mới của CÙNG máy, CÙNG khách sạn (khi chỗ giữ cũ hết
-- 10 phút hoặc khách đổi ngày). Code: backend/src/booking/guest-verification.ts.
-- Số tiền cọc lúc tiêu: chỉ dùng lại khi số này vẫn đủ số cọc đang yêu cầu. Trống: OTP
-- hoặc dòng cũ, không dùng lại.
-- ---------------------------------------------------------------------------
ALTER TABLE guest_verifications
  ADD COLUMN amount_vnd integer
    CONSTRAINT guest_verifications_amount_positive CHECK (amount_vnd > 0);

-- Dấu vết: mỗi lần bằng chứng chuyển sang chỗ giữ mới thì ghi chỗ cũ ở đây, không mất.
CREATE TABLE guest_verification_moves (
  provider text NOT NULL,
  reference_hash bytea NOT NULL,
  from_booking_id uuid NOT NULL REFERENCES bookings (id),
  to_booking_id uuid NOT NULL REFERENCES bookings (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (provider, reference_hash)
    REFERENCES guest_verifications (provider, reference_hash)
);
CREATE INDEX guest_verification_moves_reference_idx
  ON guest_verification_moves (provider, reference_hash);

-- Down Migration

DROP TABLE guest_verification_moves;
ALTER TABLE guest_verifications DROP COLUMN amount_vnd;
