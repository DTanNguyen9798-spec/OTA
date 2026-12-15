# OTA – App đặt phòng theo giờ

Monorepo cho MVP. Kiến trúc: xem tài liệu "Kiến trúc hệ thống app đặt phòng theo giờ (v0.1)".

| Thư mục | Nội dung | Công nghệ |
|---|---|---|
| `backend/` | API, modular monolith | NestJS (TypeScript) |
| `apps/customer_app/` | App Khách | Flutter |
| `apps/partner_app/` | App Đối tác / lễ tân | Flutter |
| `admin_web/` | Web quản trị | Flutter Web (đã chốt H1) |
| `infra/` | Database chạy trên máy | Docker Compose |
| `docs/` | Ghi chú, quyết định kỹ thuật | Markdown |

## Chạy lần đầu

1. Bật Docker Desktop, rồi chạy database (lệnh `copy` tạo `infra/.env` với mật khẩu mẫu; muốn đổi thì sửa file đó trước lần `up` đầu tiên). Mỗi bước dưới đây bắt đầu từ thư mục gốc:
   ```powershell
   cd infra; copy .env.example .env; docker compose up -d
   ```
2. Mở terminal mới ở thư mục gốc, chạy backend (mật khẩu trong `DATABASE_URL` của `backend/.env` phải khớp `infra/.env`):
   ```powershell
   cd backend; copy .env.example .env; npm install; npm run db:migrate; npm run db:seed; npm run start:dev
   ```
   Kiểm tra: mở http://localhost:3000/health. Script `start`, `start:dev`, `start:debug` tự nạp `backend/.env`. PowerShell báo npm bị chặn script (ExecutionPolicy) thì gõ `npm.cmd` thay `npm`.
3. Tạo tài khoản chủ khách sạn để đăng nhập app Lễ tân (khách sạn mẫu có mã `MAU`), trong một terminal khác ở thư mục gốc:
   ```powershell
   cd backend; npm run staff:owner MAU <mã nhân viên> "<tên>"
   ```
4. Chạy app Flutter (khi đã cài Flutter): xem `apps/README.md` và `apps/partner_app/README.md`.

## Database trên máy (từ `infra/docker-compose.yml`)

| Dịch vụ | Cổng | Ghi chú |
|---|---|---|
| PostgreSQL 16 + PostGIS | 5432 | db `ota`, user `ota` (mật khẩu trong `infra/.env`) |
| MongoDB 7 | 27017 | Tuỳ chọn, có thể bỏ ở MVP; chỉ chạy khi thêm `--profile mongo` |
| Redis 7 | 6379 | Backend chưa dùng; tồn phòng và giữ chỗ nằm trong PostgreSQL |
