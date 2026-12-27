# Cập nhật máy chủ lên bản mới (PowerShell)

Làm lúc vắng khách. Máy chủ đang chạy thì dừng trước, và chờ nó tự thoát để gửi xong thông báo đang gửi dở. Công cụ nào tự ép tắt sau một thời gian (Docker mặc định 10 giây) thì đặt ít nhất 30 giây.

1. Ghi lại mã bản đang chạy (cần khi phải về bản cũ): `git rev-parse HEAD`. Rồi lấy code: `git switch main; git pull`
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
   `db:migrate` chỉ chạy những migration chưa chạy. Báo lỗi thì dừng, chưa mở lại máy chủ, giữ nguyên thông báo lỗi để sửa. Thông báo có dòng `detail: 'Failing row contains ...'` là có dữ liệu khách: xoá dòng đó trước khi gửi cho ai.
4. Chỉ khi máy chủ đứng sau reverse proxy: thêm vào `backend/.env` dòng `TRUST_PROXY=1` (một proxy) hoặc IP của proxy. Không có proxy thì không khai. Có proxy mà quên khai thì mọi máy bị coi là chung một địa chỉ: người ngoài gõ sai mật khẩu 5 lần là tài khoản đó bị khoá 15 phút ở cả quầy, và giới hạn tần suất đếm chung cho mọi người. Chi tiết: `backend/.env.example`.
   Tuỳ chọn: `GUEST_MAX_UPCOMING_BOOKINGS` là số đơn chưa nhận phòng tối đa của một máy khách (không khai là 3).
5. Mở lại máy chủ (`npm.cmd run start:dev` khi thử, chạy thật dùng lệnh đang dùng) rồi mở `/health` (máy chủ đang chạy) và `/ready` (nối được database) để kiểm. Công cụ giám sát bên ngoài thì theo dõi `/ready`: mất database nó trả 503, còn `/health` vẫn 200.
6. Cài lại app Lễ tân, app Khách và web quản trị cùng đợt, để khớp với máy chủ. Bản phát hành của app Android chỉ chạy với địa chỉ **https**, mà máy chủ tự nó chỉ có http, nên chạy thật phải có reverse proxy có https (khai `TRUST_PROXY` ở bước 4). Trong `apps/partner_app` và `apps/customer_app`:
   ```
   flutter build apk --dart-define=API_BASE_URL=https://<địa chỉ máy chủ>
   ```
   Proxy đặt API dưới `/api/` thì dùng `https://<địa chỉ>/api/`, và phải bỏ tiền tố `/api` khi chuyển vào máy chủ. Proxy phải cho WebSocket đi qua ở `/front-desk` (bên ngoài là `/api/front-desk`), thiếu thì đơn mới tới app Lễ tân chậm.
   Web quản trị: lệnh ở `admin_web/README.md`.
   File khoá ký `%USERPROFILE%\.android\debug.keystore` trên máy build: chép một bản cất riêng cùng các file khoá. Hiện app ký bằng khoá này; mất nó (đổi máy, cài lại Windows) thì bản mới không cài đè được, phải gỡ app, và khách gỡ app là mất danh sách đơn trên máy.

## Riêng bản 23/12/2026: việc làm một lần sau khi cập nhật

- **Đặt lại mật khẩu** cho Chủ, Kế toán, Quản lý nào trước đây là tài khoản lễ tân do Quản lý tạo hoặc đặt lại mật khẩu. Ai đang có quyền duyệt cũng vậy: thu quyền, Chủ đặt lại mật khẩu, cấp lại. Lý do: Quản lý có thể còn biết mật khẩu cũ.
- **Số đối soát cũ có thể đổi:** đơn Zalo, Facebook không hoàn tiền mà chưa thu đồng nào không còn tính doanh thu. Xem lại báo cáo tháng trước rồi mới khoá kỳ.
- **Khoảng cách trên app Khách** chỉ hiện sau khi nhập toạ độ khách sạn (web quản trị, mục Khách sạn) và toạ độ tâm khu vực (mục Khu vực).
- **Nút Gọi khách sạn trên app Khách** chỉ hiện sau khi nhập số điện thoại công khai của khách sạn (web quản trị, mục Khách sạn).
- **Wifi cho khách** nên dùng đường mạng riêng với máy quầy: khách và quầy chung một địa chỉ mạng thì khách gõ sai mật khẩu có thể khoá tài khoản đó ở quầy 15 phút.

## Sao lưu định kỳ

- Chạy lại các lệnh ở bước 2 **mỗi ngày một lần**, không chỉ khi cập nhật. Máy chủ vẫn chạy bình thường trong lúc sao lưu.
- Ghi mã bản đang chạy (`git rev-parse HEAD`) cạnh tên file mỗi lần sao lưu: khôi phục phải dùng đúng bản code đó.
- Chép file ra **ngoài máy chủ** (ổ cứng rời hoặc máy khác): máy chủ hỏng ổ cứng thì file nằm trên đó cũng mất.
- File chứa dữ liệu khách: chỉ người cần mới mở được, và xoá bản cũ khi không còn cần.
- File `.dump` **không chứa khoá**. Cất riêng, khác chỗ với file `.dump`: `backend/.env`, `infra/.env` và file khoá Firebase. Mất `FIELD_ENCRYPTION_KEYS` thì số nhận tin của quầy không đọc lại được, phải nhập lại.

## Khôi phục từ file sao lưu

Dùng khi migration hỏng hoặc mất dữ liệu. Mọi đơn, khoản tiền ghi **sau lúc sao lưu** sẽ không có trong bản khôi phục, nên nhờ người sửa lỗi xem trước. Cách dưới đây giữ lại database cũ với tên khác, không xoá.

1. Dừng máy chủ, chưa mở lại. Giữ nguyên file `.dump` và thông báo lỗi. Dựng lại trên máy mới thì đặt `infra/.env`, `backend/.env` và file khoá Firebase đã cất riêng vào chỗ cũ trước.
2. Nạp file sao lưu vào một database mới. Lệnh nào báo lỗi thì dừng, database cũ vẫn còn nguyên. Database `ota_moi` còn từ lần làm dở trước thì `createdb` báo đã có: đổi `ota_moi` thành tên khác ở mọi lệnh.
   ```
   cd infra
   docker compose up -d --wait
   $file = "đường dẫn tới file .dump"
   docker compose cp $file postgres:/tmp/ota.dump
   docker compose exec postgres createdb -U ota ota_moi
   docker compose exec postgres pg_restore -U ota -d ota_moi --exit-on-error /tmp/ota.dump
   docker compose exec postgres rm -f /tmp/ota.dump
   ```
3. Đổi tên để máy chủ dùng bản vừa nạp. Báo "being accessed by other users" thì còn chương trình đang nối database: tắt nó rồi chạy lại. Báo `ota_cu` đã có (từ lần khôi phục trước) thì dùng tên khác, vd. `ota_cu2`.
   ```
   docker compose exec postgres psql -U ota -d postgres -c "ALTER DATABASE ota RENAME TO ota_cu"
   docker compose exec postgres psql -U ota -d postgres -c "ALTER DATABASE ota_moi RENAME TO ota"
   ```
4. Đưa code về đúng bản lúc sao lưu: `git switch --detach <mã đã ghi khi tạo file .dump đó>`, rồi trong `backend` chạy `npm.cmd ci` và `npm.cmd run build`. **Không** chạy `db:migrate`.
5. Mở máy chủ, xem `/ready`, đăng nhập và đối chiếu vài đơn gần nhất. App nào đã cài bản mới thì cài lại bản khớp với máy chủ.
6. `ota_cu` chứa dữ liệu khách: khi chắc chắn không cần nữa thì nhờ người sửa lỗi xoá.

Nên thử khôi phục một lần lúc rảnh để biết file sao lưu dùng được: chỉ làm bước 2, máy chủ không cần dừng, **không** đổi tên. Thử xong thì xoá bản thử, vì nó cũng chứa dữ liệu khách:
```
docker compose exec postgres dropdb -U ota ota_moi
```
