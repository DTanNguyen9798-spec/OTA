-- Up Migration

-- Ghi chú giải thích thừa/thiếu, người kết ca nhập lúc kết (không bắt buộc). Bất biến như phiếu:
-- trigger cash_shifts_guard chặn mọi UPDATE sau khi kết. Chỉ nằm ở cột này, không ghi vào nhật
-- ký thao tác hay log. Phiếu đã kết trước migration này không có ghi chú.
ALTER TABLE cash_shifts
  ADD COLUMN close_note text,
  ADD CONSTRAINT cash_shifts_close_note CHECK (
    close_note IS NULL
    OR (closed_at IS NOT NULL
      AND char_length(close_note) BETWEEN 1 AND 200
      AND close_note !~ '[\n\r]'));

-- Down Migration

-- Mất ghi chú đã nhập; phiếu và số tiền giữ nguyên.
ALTER TABLE cash_shifts
  DROP CONSTRAINT cash_shifts_close_note,
  DROP COLUMN close_note;
