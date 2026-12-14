# customer_app (Ngơi)

App Khách: tìm và đặt phòng theo giờ. Bản này dùng dữ liệu mẫu, chưa gọi mạng: backend chưa có API cho khách.

## Cấu trúc
- `lib/domain/`: model, quy tắc khung giờ (`stay_window.dart`), kiểm biệt danh, lỗi.
- `lib/data/`: `BookingRepository` (interface) và `FakeBookingRepository` (bản giả trong bộ nhớ).
  Sau này nối API chỉ cần thêm bản cài đặt mới và đổi chỗ khởi tạo trong `main.dart`.
- `lib/data/api/`: `ApiClient` (HTTP/JSON, đổi lỗi sang lỗi của app) và địa chỉ máy chủ.
  Đã viết sẵn cho bản nối API, **chưa được app dùng**.
  Khách được định danh bằng mã ẩn danh theo máy (`device_key.dart`), không tài khoản.
- `lib/core/clock.dart`: đồng hồ đưa từ ngoài vào, test điều khiển được thời gian.
- `lib/screens/`, `lib/ui/`: màn hình, theme, widget dùng chung.

## Địa chỉ API
Truyền qua `--dart-define`, không ghi cứng trong code:
```
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000
```
`10.0.2.2` là máy dev nhìn từ máy ảo Android. Chỉ bản debug cho gọi http không mã hoá.

## Chạy và kiểm tra
```
flutter run
dart format lib test
flutter analyze
flutter test
```
Test dùng màn hình 360 px, chữ 1.3 lần để bắt lỗi tràn chữ.
