# App lễ tân (`partner_app`)

Màn hình quầy: đăng nhập nhân viên, sơ đồ phòng, danh sách đơn, check-in/check-out, khách vãng lai, thêm giờ, chuyển phòng, xác nhận/huỷ đơn. Dữ liệu lấy từ backend, tự tải lại mỗi 20 giây.

## Chạy thử

Cần backend đang chạy ở cổng 3000 và một tài khoản nhân viên (`npm run staff:owner`, xem `CLAUDE.md`). Địa chỉ API truyền bằng `--dart-define=API_BASE_URL=...`, không có thì app chỉ hiện thông báo thiếu cấu hình.

Web (đi qua proxy trong `web_dev_config.yaml` vì backend chưa bật CORS):

```powershell
flutter run -d chrome --dart-define=API_BASE_URL=/api/
```

Máy ảo Android (bản debug mới cho gọi `http`):

```powershell
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000
```

Bản phát hành bắt buộc `https`. Bản web phát hành phải được phục vụ cùng địa chỉ với API (reverse proxy) cho tới khi backend bật CORS.

```powershell
flutter test
```

## Cấu trúc

| Thư mục | Nội dung |
|---|---|
| `lib/data/` | `api_client` (HTTP), `front_desk_api` (đường dẫn), `session` (đăng nhập, lưu token), `front_desk_store` (trạng thái quầy) |
| `lib/ui/` | Các màn hình |
| `lib/alarm/` | Chuông báo (web và điện thoại) |
| `test/fake_api.dart` | Dữ liệu giả, chỉ dùng cho test |
| `web/flutter_bootstrap.js` | Lấy CanvasKit từ máy chủ của app, không qua Google |

## Chưa có

- **Báo đơn mới:** banner và chuông đã sẵn, nhưng chưa có nguồn gọi `FrontDeskStore.announce()`. Cần WebSocket `/front-desk` và API "đã nhận đơn".
- **Mã check-in:** backend chưa cấp nên app chưa hiện.
- Đơn đã xong chỉ giữ trong 24 giờ gần nhất.
