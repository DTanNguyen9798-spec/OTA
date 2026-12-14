# App lễ tân (`partner_app`)

Màn hình quầy: đăng nhập nhân viên, sơ đồ phòng, danh sách đơn, check-in/check-out, khách vãng lai, thêm giờ, chuyển phòng, xác nhận/huỷ đơn. Dữ liệu lấy từ backend. Đơn mới được báo qua WebSocket `/front-desk`; app vẫn tự tải lại mỗi 20 giây phòng khi kênh đứt.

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

## Chưa có

- **Nút "Nhận đơn"** mới tắt chuông trên máy này, chưa gọi `POST /bookings/:id/acknowledge`. Chuông chỉ reo cho đơn máy chủ đang chờ nhận (`ack.status = waiting`); hiện chưa API nào trên `main` tạo loại đơn này.
- Đơn tới đúng lúc mất kết nối chỉ hiện trong danh sách, không reo (cần `GET /bookings?awaitingAck=true`).
- Báo đơn khi app đã đóng (FCM).
- **Mã check-in:** backend chưa cấp nên app chưa hiện.
- Đơn đã xong chỉ giữ trong 24 giờ gần nhất.
