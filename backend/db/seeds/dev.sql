-- Dữ liệu mẫu cho máy dev: 1 khách sạn, 18 phòng. Chạy lại nhiều lần không tạo trùng.
BEGIN;

INSERT INTO hotels (id, name)
VALUES ('00000000-0000-4000-8000-000000000001', 'Khách sạn mẫu')
ON CONFLICT (id) DO NOTHING;
UPDATE hotels SET code = 'MAU'
WHERE id = '00000000-0000-4000-8000-000000000001' AND code IS NULL;

INSERT INTO room_types (hotel_id, code, name, sort_order)
SELECT '00000000-0000-4000-8000-000000000001', code, name, sort_order
FROM (VALUES
  ('STANDARD', 'Standard', 1),
  ('DELUXE', 'Deluxe', 2),
  ('LUXURY', 'Luxury', 3)
) AS t (code, name, sort_order)
ON CONFLICT (hotel_id, code) DO NOTHING;

INSERT INTO rooms (hotel_id, room_type_id, code)
SELECT rt.hotel_id, rt.id, r.code
FROM (VALUES
  ('STANDARD', ARRAY['102', '202', '302', '402', '502', '602']),
  ('DELUXE', ARRAY['101', '103', '201', '203', '301', '303', '401']),
  ('LUXURY', ARRAY['403', '501', '503', '601', '603'])
) AS t (type_code, codes)
JOIN room_types rt
  ON rt.code = t.type_code AND rt.hotel_id = '00000000-0000-4000-8000-000000000001'
CROSS JOIN LATERAL unnest(t.codes) AS r (code)
ON CONFLICT (hotel_id, code) DO NOTHING;

-- GIÁ ẢO, chỉ để thử app: chủ dự án chưa đưa giá thật. Khách sạn sẽ tự cài giá.
-- Theo giờ: 2 giờ đầu trọn gói, rồi mỗi giờ thêm. Qua đêm, theo ngày: giá một đêm.
INSERT INTO room_type_rates
  (room_type_id, hotel_id, hour_first_hours, hour_first_vnd, hour_extra_vnd, night_vnd, day_vnd)
SELECT rt.id, rt.hotel_id, 2, t.hour_first, t.hour_extra, t.night, t.day
FROM (VALUES
  ('STANDARD', 150000, 40000, 300000, 450000),
  ('DELUXE', 200000, 50000, 400000, 600000),
  ('LUXURY', 280000, 70000, 550000, 800000)
) AS t (type_code, hour_first, hour_extra, night, day)
JOIN room_types rt
  ON rt.code = t.type_code AND rt.hotel_id = '00000000-0000-4000-8000-000000000001'
ON CONFLICT (room_type_id) DO NOTHING;

-- Khu vực mẫu, khớp sample_data.dart của app Khách. Khu vực thật chưa chốt.
INSERT INTO areas (id, name, sort_order)
VALUES
  ('00000000-0000-4000-8000-0000000000a1', 'Quận 1', 1),
  ('00000000-0000-4000-8000-0000000000a2', 'Quận 3', 2),
  ('00000000-0000-4000-8000-0000000000a3', 'Bình Thạnh', 3),
  ('00000000-0000-4000-8000-0000000000a4', 'Phú Nhuận', 4),
  ('00000000-0000-4000-8000-0000000000a5', 'Tân Bình', 5)
-- Không ghi đích xung đột: trùng id hay trùng tên (khu vực đã tạo tay) đều bỏ qua.
ON CONFLICT DO NOTHING;
-- Khách sạn mẫu lên app ở Quận 1. Vẫn chỉ hiện khi đã có nhân viên nhận đơn (npm run staff:owner).
-- Lấy id theo tên: Quận 1 có thể đã có sẵn với id khác.
UPDATE hotels SET area_id = (SELECT id FROM areas WHERE name = 'Quận 1')
WHERE id = '00000000-0000-4000-8000-000000000001' AND area_id IS NULL;

-- Điều khoản đã được xác nhận (docs/nghiep-vu-khach-san.md mục 3 và 12). NULL = chưa biết.
INSERT INTO channel_terms (hotel_id, channel_code, effective_from, commission_bps,
  service_fee_vnd, settlement_cycle, free_cancel_minutes)
VALUES
  ('00000000-0000-4000-8000-000000000001', 'g2j', '2026-01-01', 1620, 3000, 'semi_monthly', 0),
  ('00000000-0000-4000-8000-000000000001', 'ez_agoda', '2026-01-01', NULL, NULL, NULL, 2880),
  ('00000000-0000-4000-8000-000000000001', 'ez_trip', '2026-01-01', NULL, NULL, 'monthly', 2880)
ON CONFLICT DO NOTHING;

COMMIT;
