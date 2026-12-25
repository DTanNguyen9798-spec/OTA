-- Up Migration

-- ---------------------------------------------------------------------------
-- Câu 102 (A): "Kết ca" tiền mặt. docs/nghiep-vu-khach-san.md mục 3 "Kết ca".
--
-- Mỗi khách sạn có đúng một két đang mở (một dòng cash_shifts chưa kết, index
-- cash_shifts_one_open). Mọi khoản tiền mặt ghi mới (thu, hoàn, sửa bớt bằng tiền mặt, ai ghi
-- cũng vậy) và mọi khoản chi lấy từ két thuộc két đang mở lúc ghi: trigger gán cash_shift_id,
-- code không tự gán. Chưa có két mở thì trigger mở két mới. Kết ca đóng két; khoản ghi sau đó
-- vào két mới.
--
-- Không đồng nào thuộc hai két hay rơi giữa hai két:
-- - Gán két ngay trong INSERT, dưới khoá FOR SHARE dòng két (cash_shift_open), và
--   payments/cash_expenses không sửa được cột két sau đó.
-- - Kết ca khoá dòng két FOR UPDATE: chờ mọi lệnh ghi đang giữ két xong rồi mới cộng; lệnh ghi
--   tới sau phải chờ kết ca xong, thấy két đã đóng thì mở két mới.
-- - Số cộng do trigger tính lúc đóng (cash_shifts_guard), không nhận số từ code.
--
-- Tiền ghi trước migration này giữ cash_shift_id NULL: không thuộc két nào, không dồn vào két
-- đầu. Không đổi số đối soát hay báo cáo ngày: chỉ thêm cột, các view cũ không đọc cột này.
-- Không ghi outbox (không phải đổi trạng thái booking).
-- ---------------------------------------------------------------------------

CREATE TABLE cash_shifts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  -- Thứ tự két trong một khách sạn (két sau chỉ mở khi két trước đã đóng), để phân trang.
  seq bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  -- Lúc mở két: khoản tiền mặt hay khoản chi đầu tiên sau lần kết trước, hoặc lúc kết ca nếu
  -- cả ca không ghi gì.
  opened_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  closed_at timestamptz,
  closed_by uuid,
  -- Mã do app sinh: gửi lại lệnh kết ca không tạo hai phiếu.
  close_request_id uuid,
  -- Người kết ca nhập.
  opening_cash_vnd bigint CHECK (opening_cash_vnd >= 0),
  counted_cash_vnd bigint CHECK (counted_cash_vnd >= 0),
  -- Trigger tính lúc kết ca. Hoàn/sửa bớt là số dương.
  cash_in_vnd bigint CHECK (cash_in_vnd >= 0),
  cash_out_vnd bigint CHECK (cash_out_vnd >= 0),
  expenses_vnd bigint CHECK (expenses_vnd >= 0),
  expected_cash_vnd bigint GENERATED ALWAYS AS
    (opening_cash_vnd + cash_in_vnd - cash_out_vnd - expenses_vnd) STORED,
  -- Dương là thừa, âm là thiếu.
  difference_vnd bigint GENERATED ALWAYS AS
    (counted_cash_vnd - (opening_cash_vnd + cash_in_vnd - cash_out_vnd - expenses_vnd)) STORED,
  UNIQUE (id, hotel_id),
  UNIQUE (hotel_id, close_request_id),
  FOREIGN KEY (closed_by, hotel_id) REFERENCES staff (id, hotel_id),
  CONSTRAINT cash_shifts_closed_fields CHECK (
    (closed_at IS NULL) = (closed_by IS NULL)
    AND (closed_at IS NULL) = (close_request_id IS NULL)
    AND (closed_at IS NULL) = (opening_cash_vnd IS NULL)
    AND (closed_at IS NULL) = (counted_cash_vnd IS NULL)
    AND (closed_at IS NULL) = (cash_in_vnd IS NULL)
    AND (closed_at IS NULL) = (cash_out_vnd IS NULL)
    AND (closed_at IS NULL) = (expenses_vnd IS NULL))
);
CREATE UNIQUE INDEX cash_shifts_one_open ON cash_shifts (hotel_id) WHERE closed_at IS NULL;
CREATE INDEX cash_shifts_hotel_seq_idx ON cash_shifts (hotel_id, seq);

-- Két đang mở của khách sạn, giữ FOR SHARE tới hết transaction; chưa có thì mở két mới.
-- Hai lệnh cùng mở: index cash_shifts_one_open bắt lệnh sau chờ lệnh trước rồi dùng két đó.
-- Mỗi câu lệnh trong hàm có snapshot mới (READ COMMITTED), nên thấy két vừa đóng hay vừa mở.
CREATE FUNCTION cash_shift_open(hotel uuid) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
  shift uuid;
BEGIN
  LOOP
    SELECT id INTO shift FROM cash_shifts
      WHERE hotel_id = hotel AND closed_at IS NULL FOR SHARE;
    IF FOUND THEN
      RETURN shift;
    END IF;
    INSERT INTO cash_shifts (hotel_id) VALUES (hotel)
      ON CONFLICT (hotel_id) WHERE closed_at IS NULL DO NOTHING
      RETURNING id INTO shift;
    IF shift IS NOT NULL THEN
      RETURN shift;
    END IF;
  END LOOP;
END $$;

-- Phiếu đã kết không sửa, không xoá. Két đang mở chỉ được đóng (một lần), số cộng do trigger
-- tính dưới khoá dòng két.
CREATE FUNCTION cash_shifts_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'ket ca: khong xoa duoc'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'cash_shifts_append_only';
  END IF;
  IF OLD.closed_at IS NOT NULL THEN
    RAISE EXCEPTION 'ket ca: phieu da ket, khong sua duoc'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'cash_shift_closed';
  END IF;
  IF NEW.closed_at IS NULL OR NEW.id <> OLD.id OR NEW.hotel_id <> OLD.hotel_id
    OR NEW.opened_at <> OLD.opened_at THEN
    RAISE EXCEPTION 'ket ca: chi duoc dong ket dang mo'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'cash_shifts_close_only';
  END IF;
  SELECT COALESCE(sum(amount_vnd) FILTER (WHERE amount_vnd > 0), 0),
      COALESCE(-sum(amount_vnd) FILTER (WHERE amount_vnd < 0), 0)
    INTO NEW.cash_in_vnd, NEW.cash_out_vnd
    FROM payments WHERE cash_shift_id = OLD.id;
  SELECT COALESCE(sum(amount_vnd), 0) INTO NEW.expenses_vnd
    FROM cash_expenses WHERE shift_id = OLD.id AND voided_at IS NULL;
  RETURN NEW;
END $$;

CREATE TRIGGER cash_shifts_guard BEFORE UPDATE OR DELETE ON cash_shifts
  FOR EACH ROW EXECUTE FUNCTION cash_shifts_guard();

-- Khoản chi lặt vặt lấy từ két. Chỉ thêm; ghi nhầm thì huỷ (voided_at, voided_by) khi két còn
-- mở, dòng gốc vẫn giữ. Lý do không ghi vào nhật ký hay log ứng dụng, chỉ nằm ở đây.
CREATE TABLE cash_expenses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  -- Trigger gán két đang mở.
  shift_id uuid NOT NULL,
  amount_vnd bigint NOT NULL CHECK (amount_vnd > 0),
  reason text NOT NULL CHECK (char_length(reason) BETWEEN 1 AND 200),
  request_id uuid NOT NULL,
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  voided_at timestamptz,
  voided_by uuid,
  UNIQUE (hotel_id, request_id),
  FOREIGN KEY (shift_id, hotel_id) REFERENCES cash_shifts (id, hotel_id),
  FOREIGN KEY (created_by, hotel_id) REFERENCES staff (id, hotel_id),
  FOREIGN KEY (voided_by, hotel_id) REFERENCES staff (id, hotel_id),
  CONSTRAINT cash_expenses_voided_fields CHECK ((voided_at IS NULL) = (voided_by IS NULL))
);
CREATE INDEX cash_expenses_shift_idx ON cash_expenses (shift_id);

CREATE FUNCTION cash_expenses_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'khoan chi: khong xoa duoc, hay huy khoan chi'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'cash_expenses_append_only';
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.shift_id := cash_shift_open(NEW.hotel_id);
    NEW.voided_at := NULL;
    NEW.voided_by := NULL;
    RETURN NEW;
  END IF;
  IF OLD.voided_at IS NOT NULL OR NEW.voided_at IS NULL
    OR (NEW.id, NEW.hotel_id, NEW.shift_id, NEW.amount_vnd, NEW.reason, NEW.request_id,
        NEW.created_by, NEW.created_at)
      IS DISTINCT FROM (OLD.id, OLD.hotel_id, OLD.shift_id, OLD.amount_vnd, OLD.reason,
        OLD.request_id, OLD.created_by, OLD.created_at) THEN
    RAISE EXCEPTION 'khoan chi: chi duoc huy mot lan'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'cash_expenses_void_only';
  END IF;
  -- Két đã kết thì số đã chốt, không huỷ được nữa.
  PERFORM 1 FROM cash_shifts WHERE id = OLD.shift_id AND closed_at IS NULL FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'khoan chi: ca da ket'
      USING ERRCODE = 'check_violation', CONSTRAINT = 'cash_shift_closed';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER cash_expenses_guard BEFORE INSERT OR UPDATE OR DELETE ON cash_expenses
  FOR EACH ROW EXECUTE FUNCTION cash_expenses_guard();

-- Khoản tiền mặt ghi từ giờ thuộc két đang mở. payments chỉ thêm (payments_append_only), nên
-- két của một khoản không đổi được.
ALTER TABLE payments ADD COLUMN cash_shift_id uuid;
ALTER TABLE payments
  ADD CONSTRAINT payments_cash_shift_fkey
    FOREIGN KEY (cash_shift_id, hotel_id) REFERENCES cash_shifts (id, hotel_id),
  ADD CONSTRAINT payments_cash_shift_method CHECK (cash_shift_id IS NULL OR method = 'cash');
CREATE INDEX payments_cash_shift_idx ON payments (cash_shift_id) WHERE cash_shift_id IS NOT NULL;

CREATE FUNCTION payments_cash_shift() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.method = 'cash' THEN
    NEW.cash_shift_id := cash_shift_open(NEW.hotel_id);
  ELSE
    NEW.cash_shift_id := NULL;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER payments_cash_shift BEFORE INSERT ON payments
  FOR EACH ROW EXECUTE FUNCTION payments_cash_shift();

-- Down Migration

-- Mất phiếu kết ca, khoản chi và két của từng khoản tiền mặt; khoản tiền giữ nguyên.
DROP TRIGGER payments_cash_shift ON payments;
DROP FUNCTION payments_cash_shift();
ALTER TABLE payments DROP COLUMN cash_shift_id;
DROP TABLE cash_expenses;
DROP FUNCTION cash_expenses_guard();
DROP TABLE cash_shifts;
DROP FUNCTION cash_shifts_guard();
DROP FUNCTION cash_shift_open(uuid);
