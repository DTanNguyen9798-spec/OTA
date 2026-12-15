-- Up Migration

-- Bảng giá thường theo hạng phòng (mục 10, câu 3 của docs/nghiep-vu-khach-san.md): mỗi hạng
-- một dòng, giá cho cả ba loại lưu trú. Tiền là số nguyên VND.
-- Không có dòng = hạng chưa có giá, API trả giá null.
-- Chưa có: giá cuối tuần, lễ (bảng riêng đè lên bảng này), phụ thu quá giờ, API sửa giá.
CREATE TABLE room_type_rates (
  room_type_id uuid PRIMARY KEY,
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  -- Theo giờ: gói giờ đầu (số giờ và giá trọn gói), rồi mỗi giờ thêm.
  hour_first_hours integer NOT NULL CHECK (hour_first_hours BETWEEN 1 AND 24),
  hour_first_vnd bigint NOT NULL CHECK (hour_first_vnd >= 0),
  hour_extra_vnd bigint NOT NULL CHECK (hour_extra_vnd >= 0),
  -- Qua đêm và theo ngày: giá một đêm.
  night_vnd bigint NOT NULL CHECK (night_vnd >= 0),
  day_vnd bigint NOT NULL CHECK (day_vnd >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (room_type_id, hotel_id) REFERENCES room_types (id, hotel_id)
);
CREATE INDEX room_type_rates_hotel_idx ON room_type_rates (hotel_id);
CREATE TRIGGER room_type_rates_updated_at BEFORE UPDATE ON room_type_rates
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Down Migration

DROP TABLE room_type_rates;
