# App lễ tân (`partner_app`)

Màn hình quầy: đăng nhập nhân viên, sơ đồ phòng, danh sách đơn, check-in/check-out, khách vãng lai, thêm giờ, chuyển phòng, xác nhận/huỷ đơn, nhập đơn kênh, giá phòng, nhân viên, nhật ký, cài đặt khách sạn, hồ sơ lưu trú. Dữ liệu lấy từ backend. Đơn mới được báo qua WebSocket `/front-desk`; app vẫn tự tải lại mỗi 20 giây phòng khi kênh đứt. Chuông reo cho mọi đơn máy chủ đang chờ nhận (`ack.status = waiting`), kể cả đơn tới lúc mất mạng, và tắt ở mọi máy khi một người bấm "Nhận đơn".

## Chạy thử

Cần backend đang chạy ở cổng 3000 và một tài khoản nhân viên (`npm run staff:owner`, xem `CLAUDE.md`). Địa chỉ API truyền bằng `--dart-define=API_BASE_URL=...`, không có thì app chỉ hiện thông báo thiếu cấu hình.

Web (đi qua proxy trong `web_dev_config.yaml` vì backend chưa bật CORS):

```powershell
flutter run -d chrome --dart-define=API_BASE_URL=/api/ --dart-define=FRONT_DESK_URL=ws://localhost:3000/front-desk
```

Proxy của `flutter run` không chuyển tiếp WebSocket, nên bản web lúc phát triển nối thẳng tới backend. Không khai `FRONT_DESK_URL` thì app tự suy ra từ `API_BASE_URL` (`https` thành `wss`); reverse proxy khi chạy thật phải cho nâng cấp WebSocket.

Máy ảo Android (bản debug mới cho gọi `http`):

```powershell
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000
```

Bản phát hành bắt buộc `https` và `wss`. Bản web phát hành phải được phục vụ cùng địa chỉ với API (reverse proxy) cho tới khi backend bật CORS.

```powershell
flutter test
```

## Cấu trúc

| Thư mục | Nội dung |
|---|---|
| `lib/data/` | `api_client` (HTTP), `front_desk_api` (đường dẫn), `session` (đăng nhập, lưu token), `front_desk_channel` (WebSocket báo đơn), `front_desk_store` (trạng thái quầy) |
| `lib/ui/` | Các màn hình |
| `lib/alarm/` | Chuông báo (web và điện thoại) |
| `test/fake_api.dart` | Dữ liệu giả, chỉ dùng cho test |
| `web/flutter_bootstrap.js` | Lấy CanvasKit từ máy chủ của app, không qua Google |

### Màn phụ

Nút **Nhập đơn kênh**, **Nhân viên** và **Nhật ký thao tác** chỉ hiện khi tài khoản có quyền (theo `home_shell.dart`). Nút **Cài đặt khách sạn**, **Bảng giá phòng** và **Hồ sơ lưu trú** (trong chi tiết đơn) luôn hiện theo trạng thái; máy chủ chặn quyền thật.

- **Cài đặt khách sạn** (`hotel_settings_screen.dart`, nút `tune`): quy tắc nhận khách, phút dọn phòng và ẩn danh thông tin khách mọi nhân viên xem được, chỉ chủ hoặc quản lý sửa. Phần số nhận tin và báo lại bằng tin nhắn chỉ hiện với chủ hoặc quản lý.
- **Bảng giá phòng** (`room_rates_screen.dart`, nút `sell_outlined`): giá từng hạng theo giờ, qua đêm và theo ngày. Chỉ chủ hoặc quản lý sửa.
- **Nhân viên** (`staff_screen.dart`, nút `badge_outlined`, khi có `canManageStaff`): thêm, sửa tên và vai trò, đặt lại mật khẩu tạm, đăng xuất mọi máy, khoá hoặc mở khoá tài khoản, cấp hoặc thu quyền duyệt riêng.
- **Nhật ký thao tác** (`audit_log_screen.dart`, nút `history`, khi có `canViewAuditLog`): xem nhật ký, tải thêm từng trang.
- **Hồ sơ lưu trú** (`stay_guests_dialog.dart`, nút "Hồ sơ lưu trú" trong chi tiết đơn): hiện cho lượt chưa huỷ và chưa không đến. Nhập và xem hồ sơ khai lưu trú của từng khách trong một lượt ở. Danh sách không hiện dữ liệu khách; bấm "Xem" mới tải hồ sơ đầy đủ.
- **Nhập đơn kênh** (`channel_booking_dialog.dart`, nút `post_add`, khi có `receivesBookings`: chủ, quản lý, lễ tân): tạo đơn từ kênh tại quầy, giữ chỗ rồi xác nhận.

## Chưa có

- Khoá Firebase để báo đơn qua FCM khi app đã đóng (code đã có, chưa có khoá thì không gửi được, xem `../../docs/huong-dan-firebase.md`).
- Đơn đã xong chỉ giữ trong 24 giờ gần nhất.
