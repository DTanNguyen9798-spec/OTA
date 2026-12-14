# customer_app (Ngơi)

App Khách: tìm và đặt phòng theo giờ. Bản này dùng dữ liệu mẫu, không gọi mạng.

## Cấu trúc
- `lib/domain/`: model, quy tắc khung giờ (`stay_window.dart`), kiểm biệt danh, lỗi.
- `lib/data/`: `BookingRepository` (interface) và `FakeBookingRepository` (bản giả trong bộ nhớ).
  Sau này nối API chỉ cần thêm bản cài đặt mới và đổi chỗ khởi tạo trong `main.dart`.
- `lib/core/clock.dart`: đồng hồ đưa từ ngoài vào, test điều khiển được thời gian.
- `lib/screens/`, `lib/ui/`: màn hình, theme, widget dùng chung.

## Chạy và kiểm tra
```
flutter run
dart format lib test
flutter analyze
flutter test
```
Test dùng màn hình 360 px, chữ 1.3 lần để bắt lỗi tràn chữ.
