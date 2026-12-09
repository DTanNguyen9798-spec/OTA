# OTA – App đặt phòng theo giờ

Monorepo cho MVP. Kiến trúc: xem tài liệu "Kiến trúc hệ thống app đặt phòng theo giờ (v0.1)".

| Thư mục | Nội dung | Công nghệ |
|---|---|---|
| `backend/` | API, modular monolith | NestJS (TypeScript) |
| `apps/customer_app/` | App Khách | Flutter |
| `apps/partner_app/` | App Đối tác / lễ tân | Flutter |
| `admin_web/` | Web quản trị | Chờ chốt H1 (Flutter Web hoặc Next.js) |
| `infra/` | Database chạy trên máy | Docker Compose |
| `docs/` | Ghi chú, quyết định kỹ thuật | Markdown |

## Chạy lần đầu

1. Bật Docker Desktop, rồi chạy database:
   ```powershell
   cd infra; docker compose up -d
   ```
2. Chạy backend:
   ```powershell
   cd backend; copy .env.example .env; npm install; npm run start:dev
   ```
   Kiểm tra: mở http://localhost:3000/health
3. Tạo app Flutter (khi đã cài Flutter): xem `apps/README.md`.

## Database trên máy (từ `infra/docker-compose.yml`)

| Dịch vụ | Cổng | Ghi chú |
|---|---|---|
| PostgreSQL 16 + PostGIS | 5432 | db `ota`, user `ota` (mật khẩu trong `infra/.env`) |
| MongoDB 7 | 27017 | Tuỳ chọn, có thể bỏ ở MVP |
| Redis 7 | 6379 | Cache tồn phòng, khoá giữ chỗ |
