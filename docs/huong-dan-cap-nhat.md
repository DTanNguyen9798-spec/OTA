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
4. Chỉ khi máy chủ đứng sau reverse proxy: thêm vào `backend/.env` dòng `TRUST_PROXY=1` (một proxy) hoặc IP của proxy. Không có proxy thì không khai. Có proxy mà quên khai thì mọi máy bị coi là chung một địa chỉ: người ngoài gõ sai mật khẩu 5 lần là tài khoản đó bị khoá 15 phút ở cả quầy, và giới hạn tần suất đếm chung cho mọi người. Chi tiết: `backend/.env.example`.
   Tuỳ chọn: `GUEST_MAX_UPCOMING_BOOKINGS` là số đơn chưa nhận phòng tối đa của một máy khách (không khai là 3).
5. Mở lại máy chủ (`npm.cmd run start:dev` khi thử, chạy thật dùng lệnh đang dùng) rồi mở `/health` (máy chủ đang chạy) và `/ready` (nối được database) để kiểm. Công cụ giám sát bên ngoài thì theo dõi `/ready`: mất database nó trả 503, còn `/health` vẫn 200.
6. Cài lại app Lễ tân, app Khách và web quản trị cùng đợt, để khớp với máy chủ.

## Riêng bản 23/12/2026: việc làm một lần sau khi cập nhật

- **Đặt lại mật khẩu** cho Chủ, Kế toán, Quản lý nào trước đây là tài khoản lễ tân do Quản lý tạo hoặc đặt lại mật khẩu. Ai đang có quyền duyệt cũng vậy: thu quyền, Chủ đặt lại mật khẩu, cấp lại. Lý do: Quản lý có thể còn biết mật khẩu cũ.
- **Số đối soát cũ có thể đổi:** đơn Zalo, Facebook không hoàn tiền mà chưa thu đồng nào không còn tính doanh thu. Xem lại báo cáo tháng trước rồi mới khoá kỳ.
- **Khoảng cách trên app Khách** chỉ hiện sau khi nhập toạ độ khách sạn (web quản trị, mục Khách sạn) và toạ độ tâm khu vực (mục Khu vực).
- **Nút Gọi khách sạn trên app Khách** chỉ hiện sau khi nhập số điện thoại công khai của khách sạn (web quản trị, mục Khách sạn).
- **Wifi cho khách** nên dùng đường mạng riêng với máy quầy: khách và quầy chung một địa chỉ mạng thì khách gõ sai mật khẩu có thể khoá tài khoản đó ở quầy 15 phút.

## Migration hỏng, cần về bản cũ

Không mở lại máy chủ. Giữ nguyên file `.dump` và thông báo lỗi. Khôi phục (`pg_restore`) sẽ xoá dữ liệu phát sinh sau lúc sao lưu, nên nhờ người sửa lỗi xem trước.
