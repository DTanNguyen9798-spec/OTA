# Web quản trị (Flutter Web)

Web cho **quản trị toàn hệ thống** (chủ dự án, nhân viên nền tảng), không phải người của khách sạn. Chủ dự án chốt H1: dùng Flutter Web.

Đã có:
- **Đăng nhập** bằng token quản trị hệ thống. Backend không có mật khẩu cho quản trị hệ thống: chạy trên máy chủ `npm run platform:admin grant <mã> "<tên>"` (thư mục `backend`), dán token `pa_...` in ra (dùng 12 giờ, chỉ hiện một lần). Web gọi `GET /platform/me` để kiểm; nút đăng xuất gọi `POST /platform/logout` (thu hồi phiên, ghi `platform_audit_log`).
- **Cài đặt:** công tắc "Ẩn danh thông tin khách trong app Khách" (`GET/PATCH /platform/guest-privacy`, bảng `platform_settings`). Tắt ẩn danh phải xác nhận. Đơn app Khách chỉ hiện họ tên khi cả nút này và nút của khách sạn đều tắt (xem `docs/nghiep-vu-khach-san.md` mục 5 và 11).
- **Khu vực:** xem, thêm, đổi tên, đổi thứ tự, đặt toạ độ tâm, xoá (`GET/POST /platform/areas`, `PATCH/DELETE /platform/areas/:id`). Xoá phải xác nhận và chỉ được khi chưa có khách sạn nào gắn khu vực; còn gắn thì máy chủ trả 409 `area_in_use`, gỡ khu vực khỏi các khách sạn đó trước.
- **Kênh:** xem, thêm, đổi tên, bật/tắt kênh bán (`GET/POST /platform/channels`, `PATCH /platform/channels/:code`). Không xoá, không đổi mã, "có mã đơn" chỉ chọn lúc tạo. Tắt kênh phải xác nhận; kênh app Khách và tại quầy luôn bật.
- **Điều khoản kênh:** xem và thêm điều khoản theo kênh (hiệu lực từ ngày mai, không sửa hay xoá dòng cũ).
- **Hạng phòng kênh:** map tên hạng phòng của kênh sang hạng phòng từng khách sạn (`/platform/hotels/:hotelCode/channel-room-map`).
- **Mở chặn:** mở chặn máy khách bị chặn giữ chỗ vì không đến (`POST /platform/guest-devices/unblock`, câu 62). Nhập mã khách sạn và mã một đơn khách đã đặt qua app, xác nhận; web hiện số lượt không đến đã xoá. Không đổi trạng thái đơn, không đổi tiền, không hiện mã máy hay thông tin khách.
- **Khách sạn:** danh sách khách sạn; sửa địa chỉ, toạ độ (chép từ Google Maps) và số điện thoại công khai (`address`, `lat`, `lng`, `phone`; chỉ gửi phần đã sửa, để trống là xoá) (`GET /platform/hotels`, `PUT /platform/hotels/:hotelCode/location`). App Khách chỉ hiện khoảng cách khi khu vực có toạ độ tâm và khách sạn có toạ độ; hiện địa chỉ, nút Chỉ đường và nút Gọi khi đã nhập.
- **Thư đến:** thư của kênh cần xem tay mà máy chủ không nhận ra khách sạn (`GET /platform/inbound-emails`): lý do, giờ nhận, người gửi, mã thư để tìm thư gốc. Lọc "Cần xem" / "Thư đã xử lý" (`?status=`); nút "Đã xử lý" có hỏi lại (`POST /platform/inbound-emails/:id/handled`), không hoàn tác được. Có cảnh báo khi máy chủ không đọc được hộp thư quá 10 phút (`GET /platform/inbound-emails/mailbox`).
- **Người gửi kênh:** địa chỉ email mà kênh dùng để gửi booking và tên miền DKIM, khai theo kênh, chung cho mọi khách sạn (`GET/POST /platform/channel-senders`, `PATCH /platform/channel-senders/:id`). Không xoá, không đổi địa chỉ: khai sai thì tắt và khai dòng mới. Máy chủ **chưa dùng** danh sách này để lọc thư.
- **Nhật ký:** thao tác của quản trị hệ thống, mới nhất trước, 50 dòng mỗi trang (`GET /platform/audit-log?limit=&before=`): hành động, giờ, mã quản trị viên, loại và id đối tượng (UUID rút còn 8 ký tự, có nút chép bản đầy đủ). API không trả `details`.

Quyền thật do backend kiểm (`PlatformPolicy`); token nhân viên khách sạn, kể cả chủ, bị từ chối.

## Chạy thử

Cần backend chạy ở cổng 3000 và một token (`npm run platform:admin grant QTHT "Tên"`). Backend chưa bật CORS nên lúc phát triển đi qua proxy trong `web_dev_config.yaml`:

```powershell
$env:PUB_CACHE = "D:\dev\pub-cache"
flutter pub get
flutter run -d chrome --dart-define=API_BASE_URL=/api/
```

Không có `API_BASE_URL` thì web chỉ hiện thông báo thiếu cấu hình. Bản phát hành bắt buộc `https` và phải được phục vụ **cùng địa chỉ với API** (reverse proxy, vd. `/admin/` và `/api/`) cho tới khi backend bật CORS:

```powershell
flutter build web --base-href /admin/ --dart-define=API_BASE_URL=/api/
```

`--base-href` phải khớp đường dẫn đặt web, thiếu thì ra trang trắng. Proxy phải bỏ tiền tố `/api` khi chuyển vào backend (backend không có tiền tố chung).

Bản xem thử không cần máy chủ (dữ liệu bịa trong bộ nhớ), ghi ra thư mục riêng để không đăng nhầm:

```powershell
flutter build web --release --no-web-resources-cdn -t lib/main_demo.dart -o build/demo
```

Kiểm tra:

```powershell
flutter analyze
flutter test
```

## Cấu trúc

| Đường dẫn | Nội dung |
| --- | --- |
| `lib/config.dart` | Đọc `API_BASE_URL` |
| `lib/data/api_client.dart` | HTTP + JSON, gắn token, 401 thì về màn đăng nhập |
| `lib/data/session.dart` | Đăng nhập bằng token, lưu phiên, đăng xuất |
| `lib/data/admin_api.dart` | API quản trị: nút ẩn danh, khu vực, kênh, điều khoản kênh, hạng phòng kênh, mở chặn máy khách, thư đến, người gửi kênh, toạ độ, địa chỉ và số điện thoại khách sạn |
| `lib/ui/` | Màn đăng nhập, khung menu, Cài đặt, Khu vực, Kênh, Điều khoản kênh, Hạng phòng kênh, Mở chặn, Khách sạn, Thư đến, Người gửi kênh, Nhật ký quản trị |
| `web/flutter_bootstrap.js` | Lấy CanvasKit từ máy chủ của web, không qua Google |

## Lưu ý

- **Tránh (lỗi dart2js của Dart 3.14.2, chỉ bản web release):** biến cục bộ `X? loi;` gán trong try/catch, sau đó vừa so `null` vừa bị closure (`setState`) bắt. Chép sang `final` ngay sau try/catch rồi chỉ dùng bản chép.

- Token lưu trong trình duyệt bằng `flutter_secure_storage` (bản web: localStorage, có mã hoá nhưng khoá cũng nằm trong trình duyệt). Dùng máy riêng; xong việc bấm **Đăng xuất** để thu hồi token trên máy chủ.
- Không ghi log body hay header (có token).
