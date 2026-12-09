-- Chạy một lần khi container Postgres được tạo lần đầu.
CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS pgcrypto;   -- gen_random_uuid(), mã hoá trường nhạy cảm
CREATE EXTENSION IF NOT EXISTS btree_gist; -- ràng buộc chống đặt trùng theo khoảng thời gian
