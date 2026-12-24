-- Up Migration

-- ---------------------------------------------------------------------------
-- Giá riêng theo ngày, thứ trong tuần, khung giờ, đè lên giá thường của hạng
-- (room_type_rates). Chỉ dùng cho giá app Khách. Luật nào thắng: xem
-- backend/src/booking/rate-rule.ts. Ràng buộc khớp với backend/src/hotel/rate-rules.ts.
-- ---------------------------------------------------------------------------
CREATE TABLE room_rate_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hotel_id uuid NOT NULL REFERENCES hotels (id),
  room_type_id uuid NOT NULL,
  name text NOT NULL,
  -- Ngày cụ thể (lễ), tính cả hai đầu. NULL = không giới hạn ngày.
  date_from date,
  date_to date,
  -- 1 = Thứ Hai ... 7 = Chủ nhật. NULL = mọi thứ.
  weekdays smallint[],
  -- Giờ khách sạn, gồm time_from, không gồm time_to. time_from > time_to là qua nửa đêm,
  -- ngày và thứ xét theo ngày khung bắt đầu. NULL = cả ngày.
  time_from time,
  time_to time,
  hour_first_hours integer NOT NULL CHECK (hour_first_hours BETWEEN 1 AND 24),
  hour_first_vnd bigint NOT NULL CHECK (hour_first_vnd BETWEEN 0 AND 1000000000),
  hour_extra_vnd bigint NOT NULL CHECK (hour_extra_vnd BETWEEN 0 AND 1000000000),
  night_vnd bigint NOT NULL CHECK (night_vnd BETWEEN 0 AND 1000000000),
  day_vnd bigint NOT NULL CHECK (day_vnd BETWEEN 0 AND 1000000000),
  -- Quyết định luật nào "tạo sau". Lấy giờ thật (không phải giờ mở transaction) vì máy chủ
  -- thêm luật sau khi đã khoá hạng phòng.
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  -- Khoá ngoại kép: không trỏ sang hạng phòng của khách sạn khác.
  CONSTRAINT room_rate_rules_room_type_fkey
    FOREIGN KEY (room_type_id, hotel_id) REFERENCES room_types (id, hotel_id),
  CONSTRAINT room_rate_rules_name_valid
    CHECK (name = btrim(name) AND char_length(name) BETWEEN 1 AND 60),
  CONSTRAINT room_rate_rules_dates_valid
    CHECK ((date_from IS NULL) = (date_to IS NULL) AND date_from <= date_to),
  -- Mỗi phần tử là 1..7, không trùng, không NULL, không rỗng: số thứ khác nhau có mặt phải
  -- bằng số phần tử.
  CONSTRAINT room_rate_rules_weekdays_valid CHECK (
    weekdays IS NULL OR (
      array_position(weekdays, NULL) IS NULL
      AND cardinality(weekdays) > 0
      AND cardinality(weekdays) =
        (1 = ANY (weekdays))::int + (2 = ANY (weekdays))::int + (3 = ANY (weekdays))::int
        + (4 = ANY (weekdays))::int + (5 = ANY (weekdays))::int + (6 = ANY (weekdays))::int
        + (7 = ANY (weekdays))::int
    )
  ),
  -- Tới phút, và không nhận 24:00 (PostgreSQL cho phép, ứng dụng thì không).
  CONSTRAINT room_rate_rules_times_valid CHECK (
    (time_from IS NULL) = (time_to IS NULL)
    AND time_from <> time_to
    AND time_from < '24:00' AND time_to < '24:00'
    AND extract(second FROM time_from) = 0 AND extract(second FROM time_to) = 0
  ),
  CONSTRAINT room_rate_rules_has_condition CHECK (
    date_from IS NOT NULL OR weekdays IS NOT NULL OR time_from IS NOT NULL
  )
);
CREATE INDEX room_rate_rules_hotel_idx ON room_rate_rules (hotel_id);
CREATE INDEX room_rate_rules_room_type_idx ON room_rate_rules (room_type_id, created_at, id);
CREATE TRIGGER room_rate_rules_updated_at BEFORE UPDATE ON room_rate_rules
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Down Migration

DROP TABLE room_rate_rules;
