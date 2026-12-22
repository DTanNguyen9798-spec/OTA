# Cập nhật máy chủ lên bản mới (PowerShell)

Làm lúc vắng khách. Máy chủ đang chạy thì dừng trước, và chờ nó tự thoát để gửi xong thông báo đang gửi dở. Công cụ nào tự ép tắt sau một thời gian (Docker mặc định 10 giây) thì đặt ít nhất 30 giây.

1. Lấy code: `git switch main; git pull`
2. Sao lưu database. Lệnh nào báo lỗi thì dừng, chưa làm bước 3. File `.dump` chứa dữ liệu khách: cất chỗ riêng, không commit.
   ```
   cd infra
   docker compose up -d --wait
   $file = "$HOME\ota-truoc-cap-nhat-$(Get-Date -Format yyyyMMdd-HHmm).dump"
   docker compose exec postgres rm -f /tmp/ota.dump
   docker compose exec postgres pg_dump -U ota -d ota -Fc -f /tmp/ota.dump
   docker compose cp postgres:/tmp/ota.dump $file
   docker compose exec postgres rm -f /tmp/ota.dump
   Get-Item $file
   ```
   Dòng cuối phải hiện file có dung lượng lớn hơn 0.
3. Cài và cập nhật database:
   ```
   cd ..\backend
   npm.cmd ci
   npm.cmd run db:migrate
   npm.cmd run build
   ```
   `db:migrate` chỉ chạy những migration chưa chạy. Báo lỗi thì dừng, chưa mở lại máy chủ, giữ nguyên thông báo lỗi để sửa.
4. Chỉ khi máy chủ đứng sau reverse proxy: thêm vào `backend/.env` dòng `TRUST_PROXY=1` (một proxy) hoặc IP của proxy. Không có proxy thì không khai. Chi tiết: `backend/.env.example`.
5. Mở lại máy chủ (`npm.cmd run start:dev` khi thử, chạy thật dùng lệnh đang dùng) rồi mở `/health` để kiểm.
6. Cài lại app Lễ tân, app Khách và web quản trị cùng đợt, để khớp với máy chủ.

## Migration hỏng, cần về bản cũ

Không mở lại máy chủ. Giữ nguyên file `.dump` và thông báo lỗi. Khôi phục (`pg_restore`) sẽ xoá dữ liệu phát sinh sau lúc sao lưu, nên nhờ người sửa lỗi xem trước.
