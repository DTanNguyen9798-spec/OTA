-- Up Migration

-- ---------------------------------------------------------------------------
-- Thứ tự lịch sử chuyển cọc (`guest_verification_moves`, migration 1797650000000).
-- `created_at DEFAULT now()` là giờ BẮT ĐẦU transaction, không phải lúc ghi: transaction
-- mở trước mà chờ khoá lâu hơn thì ghi sau nhưng mang giờ sớm hơn, nên xếp theo
-- `created_at` có thể sai thứ tự khi đồng thời.
--
-- Chọn cột số thứ tự tăng dần (identity), không dùng `clock_timestamp()` làm khoá xếp:
-- số lấy từ sequence lúc INSERT, mà mọi lần chuyển của cùng một bằng chứng đều ghi SAU
-- khi khoá dòng `guest_verifications` của nó (xem `GuestVerifier.move`), nên số luôn tăng
-- theo đúng thứ tự chuyển. `clock_timestamp()` phụ thuộc đồng hồ máy chủ (chỉnh giờ, NTP
-- lùi giờ) và có thể trùng nhau, không bảo đảm thứ tự.
-- `created_at` vẫn giữ để xem giờ; đổi mặc định sang `clock_timestamp()` cho đúng lúc ghi.
-- Không xoá dữ liệu: dòng cũ được đánh số theo `created_at` (trùng thì theo vị trí lưu).
-- Xếp lịch sử: `ORDER BY seq`.
-- ---------------------------------------------------------------------------
ALTER TABLE guest_verification_moves ADD COLUMN seq bigint;

UPDATE guest_verification_moves m
SET seq = o.n
FROM (
  SELECT ctid, row_number() OVER (ORDER BY created_at, ctid) AS n
  FROM guest_verification_moves
) o
WHERE m.ctid = o.ctid;

ALTER TABLE guest_verification_moves
  ALTER COLUMN seq SET NOT NULL,
  ALTER COLUMN seq ADD GENERATED ALWAYS AS IDENTITY,
  ALTER COLUMN created_at SET DEFAULT clock_timestamp(),
  ADD CONSTRAINT guest_verification_moves_seq_key UNIQUE (seq);

-- Số tiếp theo sau dòng cũ lớn nhất.
SELECT setval(
  pg_get_serial_sequence('guest_verification_moves', 'seq'),
  COALESCE((SELECT max(seq) FROM guest_verification_moves), 0) + 1,
  false
);

-- Tra lịch sử một bằng chứng theo thứ tự.
CREATE INDEX guest_verification_moves_reference_seq_idx
  ON guest_verification_moves (provider, reference_hash, seq);
DROP INDEX guest_verification_moves_reference_idx;

-- Down Migration

CREATE INDEX guest_verification_moves_reference_idx
  ON guest_verification_moves (provider, reference_hash);
DROP INDEX guest_verification_moves_reference_seq_idx;
ALTER TABLE guest_verification_moves
  DROP CONSTRAINT guest_verification_moves_seq_key,
  ALTER COLUMN created_at SET DEFAULT now(),
  DROP COLUMN seq;
