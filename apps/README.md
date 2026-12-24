# Ứng dụng di động (Flutter)

Đã tạo `customer_app` và `partner_app`. `partner_app` đã nối backend; `customer_app` nối backend khi có `API_BASE_URL` (lớp gọi API trong `lib/data/api/`), không có thì chạy bằng dữ liệu mẫu (`FakeBookingRepository`). Lệnh tạo dùng để tham khảo, không cần chạy lại:

```powershell
flutter create --org vn.ota --project-name customer_app --platforms android,ios customer_app
```

```powershell
flutter create --org vn.ota --project-name partner_app --platforms android,ios,web partner_app
```

- `customer_app`: app Khách (tìm phòng theo khu vực, đặt theo giờ, đặt ẩn danh).
- `partner_app`: app Đối tác / lễ tân (nhận đơn, chuông, tồn phòng, PMS mini). Có thêm `web` để chạy trên tablet hoặc trình duyệt ở quầy.

Mã định danh Android hiện tại (`applicationId`): app Khách `vn.omegav.khach`, app Lễ tân `vn.omegav.letan` (`namespace` vẫn là `vn.ota.*`). Mã này rất khó đổi sau khi đưa lên store.

**Tránh trong Dart (lỗi dart2js của Dart 3.14.2 ở bản web release):** biến cục bộ `X? loi;` gán trong try/catch, sau đó vừa so `null` vừa bị closure (`setState`) bắt. Chép sang `final` ngay sau try/catch rồi chỉ dùng bản chép.
