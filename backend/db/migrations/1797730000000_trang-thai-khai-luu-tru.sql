-- Up Migration

-- ---------------------------------------------------------------------------
-- Trạng thái khai lưu trú từng người (docs/nghiep-vu-khach-san.md mục 5).
-- Mỗi dòng là một LẦN KHAI: quầy bấm "đã khai" cho một hồ sơ `stay_guests`. App không gửi
-- gì ra ngoài: quầy tự khai ở nơi khác rồi đánh dấu ở đây.
--
-- Trạng thái tính khi đọc, không lưu:
--   chưa có lần khai nào                           -> `not_declared` (CHƯA KHAI)
--   hash hồ sơ hiện tại = hash của lần khai cuối   -> `declared`     (ĐÃ KHAI)
--   khác                                           -> `outdated`     (ĐÃ KHAI — HỒ SƠ ĐÃ CẬP NHẬT)
--
-- Chỉ lưu hash (sha256 của hồ sơ lúc khai), KHÔNG lưu bản chụp hồ sơ: tránh nhân đôi dữ
-- liệu khách khi thời hạn lưu và cách xoá còn chưa chốt (mục 5). Bản chụp: chưa làm.
-- Không có thời hạn khai: tài liệu không nêu, không tự đặt.
-- Chỉ thêm, không sửa, không xoá (đánh dấu nhầm: chưa có cách gỡ).
-- ---------------------------------------------------------------------------

-- Để khoá ngoại theo cặp (hồ sơ, khách sạn): lần khai không gắn nhầm sang khách sạn khác.
ALTER TABLE stay_guests
  ADD CONSTRAINT stay_guests_id_hotel_key UNIQUE (id, hotel_id);

CREATE TABLE stay_declarations (
  -- Số tăng dần: lần khai cuối là id lớn nhất (hai lần cùng giây vẫn phân biệt được).
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  stay_guest_id uuid NOT NULL,
  profile_hash text NOT NULL CHECK (profile_hash ~ '^[0-9a-f]{64}$'),
  declared_by uuid NOT NULL,
  declared_at timestamptz NOT NULL DEFAULT now(),

  FOREIGN KEY (stay_guest_id, hotel_id) REFERENCES stay_guests (id, hotel_id),
  FOREIGN KEY (declared_by, hotel_id) REFERENCES staff (id, hotel_id)
);
COMMENT ON TABLE stay_declarations IS
  'Lần quầy đánh dấu đã khai lưu trú. Chỉ hash hồ sơ, không có dữ liệu khách. Chỉ thêm.';
CREATE INDEX stay_declarations_guest_idx ON stay_declarations (stay_guest_id, id);

CREATE FUNCTION stay_declarations_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'lan khai luu tru: chi duoc them'
    USING ERRCODE = 'check_violation', CONSTRAINT = 'stay_declarations_append_only';
END $$;

CREATE TRIGGER stay_declarations_append_only BEFORE UPDATE OR DELETE ON stay_declarations
  FOR EACH ROW EXECUTE FUNCTION stay_declarations_append_only();

-- Down Migration

DROP TABLE stay_declarations;
DROP FUNCTION stay_declarations_append_only();
ALTER TABLE stay_guests DROP CONSTRAINT stay_guests_id_hotel_key;
