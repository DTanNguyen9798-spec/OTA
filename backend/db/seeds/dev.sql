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

COMMIT;
