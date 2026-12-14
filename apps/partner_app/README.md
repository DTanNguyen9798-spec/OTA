# App lễ tân (`partner_app`)

Màn hình quầy: sơ đồ phòng, đơn mới kèm chuông, check-in/check-out, khách vãng lai, thêm giờ, chuyển phòng.

**Đang chạy bằng dữ liệu giả** (`lib/data/demo_data.dart`), chưa nối API. Tắt app là mất dữ liệu.

## Chạy thử

```powershell
flutter run -d chrome
```

```powershell
flutter test
```

## Cấu trúc

| Thư mục | Nội dung |
|---|---|
| `lib/data/` | Mô hình và trạng thái quầy. `front_desk_store.dart` là chỗ sẽ gọi API |
| `lib/ui/` | Các màn hình |
| `lib/alarm/` | Chuông báo (web và điện thoại) |
| `web/flutter_bootstrap.js` | Lấy CanvasKit từ máy chủ của app, không qua Google |
