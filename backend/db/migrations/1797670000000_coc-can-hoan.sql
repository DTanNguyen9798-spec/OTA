-- Up Migration

-- ---------------------------------------------------------------------------
-- Đánh dấu cọc cần hoàn khi đơn bị huỷ (chủ dự án chốt: khách sạn huỷ chỗ thì hoàn đủ
-- cọc; khách tự huỷ đơn thì theo hạn huỷ đã chốt). CHỈ đánh dấu, không hoàn tiền thật.
-- Code ghi trong cùng transaction đổi đơn sang `cancelled`:
-- backend/src/booking/guest-verification.ts (`markDepositRefund`).
-- Số cần hoàn là `amount_vnd` (số cọc lúc tiêu), hoàn đủ.
-- ---------------------------------------------------------------------------
ALTER TABLE guest_verifications
  ADD COLUMN refund_reason text
    CONSTRAINT guest_verifications_refund_reason
    CHECK (refund_reason IN ('hotel_cancelled', 'guest_cancelled')),
  ADD COLUMN refund_marked_at timestamptz,
  -- Có lý do thì có giờ đánh dấu và ngược lại.
  ADD CONSTRAINT guest_verifications_refund_marked
    CHECK ((refund_reason IS NULL) = (refund_marked_at IS NULL)),
  -- OTP (và dòng cũ không có số tiền) không phải tiền: không bao giờ cần hoàn.
  ADD CONSTRAINT guest_verifications_refund_deposit_only
    CHECK (refund_reason IS NULL OR amount_vnd IS NOT NULL);

-- Tra các cọc đang chờ hoàn.
CREATE INDEX guest_verifications_refund_idx
  ON guest_verifications (refund_marked_at) WHERE refund_reason IS NOT NULL;

-- Down Migration

-- CẢNH BÁO: rollback xoá hai cột trên, làm MẤT danh sách cọc cần hoàn (lý do, giờ đánh
-- dấu). Chưa có nơi nào khác lưu danh sách này. Muốn rollback trên dữ liệu thật thì xuất
-- trước: SELECT * FROM guest_verifications WHERE refund_reason IS NOT NULL.

DROP INDEX guest_verifications_refund_idx;
ALTER TABLE guest_verifications
  DROP CONSTRAINT guest_verifications_refund_deposit_only,
  DROP CONSTRAINT guest_verifications_refund_marked,
  DROP COLUMN refund_marked_at,
  DROP COLUMN refund_reason;
