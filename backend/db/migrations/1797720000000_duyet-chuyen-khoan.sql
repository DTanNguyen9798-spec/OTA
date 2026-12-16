-- Up Migration

-- ---------------------------------------------------------------------------
-- Duyệt chuyển khoản (docs/nghiep-vu-khach-san.md, mục 3). Mỗi khoản thu GỐC bằng chuyển
-- khoản (amount_vnd > 0, method = 'banking') có đúng một dòng trạng thái ở
-- `payment_reviews`. Dòng điều chỉnh (số âm) không có dòng riêng: nó làm đổi số phải nhận
-- của khoản gốc. status:
--   pending            chờ duyệt
--   reviewed           đã duyệt (xem outcome)
--   reconciled_direct  khách đã check-in rồi mới chuyển: vào thẳng đối soát, không duyệt
--   re_review          lễ tân sửa số tiền sau khi đã duyệt: chờ duyệt lại
-- Mọi lần duyệt ghi thêm vào `payment_review_log` (chỉ thêm), có mã yêu cầu để bấm hai
-- lần không ghi trùng.
-- ---------------------------------------------------------------------------

-- Để bảng duyệt trỏ khoá ngoại về đúng khách sạn và booking của khoản thu.
ALTER TABLE payments
  ADD CONSTRAINT payments_id_hotel_booking_key UNIQUE (id, hotel_id, booking_id);

CREATE TABLE payment_reviews (
  payment_id uuid PRIMARY KEY,
  hotel_id uuid NOT NULL,
  booking_id uuid NOT NULL,
  status text NOT NULL
    CHECK (status IN ('pending', 'reviewed', 'reconciled_direct', 're_review')),
  -- Kết quả lần duyệt gần nhất. Chờ duyệt lại vẫn giữ để người duyệt thấy lần trước.
  outcome text CHECK (outcome IN ('matched', 'mismatched', 'not_received', 'cancelled')),
  received_vnd bigint CHECK (received_vnd >= 0),
  -- Số phải nhận lúc duyệt (khoản gốc + điều chỉnh bằng chuyển khoản).
  expected_vnd bigint CHECK (expected_vnd >= 0),
  reviewed_by uuid,
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (payment_id, hotel_id, booking_id)
    REFERENCES payments (id, hotel_id, booking_id),
  FOREIGN KEY (reviewed_by, hotel_id) REFERENCES staff (id, hotel_id),
  CHECK ((outcome IS NULL) = (received_vnd IS NULL)
    AND (outcome IS NULL) = (expected_vnd IS NULL)
    AND (outcome IS NULL) = (reviewed_by IS NULL)
    AND (outcome IS NULL) = (reviewed_at IS NULL)),
  CHECK (status NOT IN ('reviewed', 're_review') OR outcome IS NOT NULL),
  CHECK (status NOT IN ('pending', 'reconciled_direct') OR outcome IS NULL)
);
-- Hàng chờ của một khách sạn.
CREATE INDEX payment_reviews_queue_idx ON payment_reviews (hotel_id, created_at)
  WHERE status IN ('pending', 're_review');

CREATE TABLE payment_review_log (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  hotel_id uuid NOT NULL,
  payment_id uuid NOT NULL,
  booking_id uuid NOT NULL,
  -- Một lần bấm duyệt (có thể nhiều khoản) dùng chung một mã.
  request_id uuid NOT NULL,
  outcome text NOT NULL
    CHECK (outcome IN ('matched', 'mismatched', 'not_received', 'cancelled')),
  received_vnd bigint NOT NULL CHECK (received_vnd >= 0),
  expected_vnd bigint NOT NULL CHECK (expected_vnd >= 0),
  -- Trạng thái trước lần duyệt này.
  previous_status text NOT NULL CHECK (previous_status IN ('pending', 'reviewed', 're_review')),
  -- Ghi chú nội bộ của người duyệt. Không đưa vào audit_log.
  note text CHECK (char_length(note) <= 500),
  reviewer_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (hotel_id, request_id, payment_id),
  FOREIGN KEY (payment_id, hotel_id, booking_id)
    REFERENCES payments (id, hotel_id, booking_id),
  FOREIGN KEY (reviewer_id, hotel_id) REFERENCES staff (id, hotel_id)
);
CREATE INDEX payment_review_log_payment_idx ON payment_review_log (payment_id, id);

CREATE FUNCTION payment_review_log_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'nhat ky duyet chuyen khoan: chi duoc them'
    USING ERRCODE = 'check_violation', CONSTRAINT = 'payment_review_log_append_only';
END $$;

CREATE TRIGGER payment_review_log_append_only BEFORE UPDATE OR DELETE ON payment_review_log
  FOR EACH ROW EXECUTE FUNCTION payment_review_log_append_only();

-- Khoản chuyển khoản đã ghi trước migration này: cùng quy tắc với code
-- (`initialReviewStatus`): booking đã có lượt ở check-in trước lúc ghi tiền thì vào thẳng
-- đối soát, còn lại chờ duyệt.
INSERT INTO payment_reviews (payment_id, hotel_id, booking_id, status, created_at)
SELECT p.id, p.hotel_id, p.booking_id,
  CASE WHEN EXISTS (
    SELECT 1 FROM booking_rooms br
    WHERE br.booking_id = p.booking_id AND br.checked_in_at <= p.created_at
  ) THEN 'reconciled_direct' ELSE 'pending' END,
  p.created_at
FROM payments p
WHERE p.method = 'banking' AND p.amount_vnd > 0;

-- Down Migration

DROP TABLE payment_review_log;
DROP FUNCTION payment_review_log_append_only();
DROP TABLE payment_reviews;
ALTER TABLE payments DROP CONSTRAINT payments_id_hotel_booking_key;
