# Ứng dụng di động (Flutter)

Đã tạo `customer_app` và `partner_app`. `partner_app` đã nối backend; `customer_app` nối backend khi có `API_BASE_URL` (lớp gọi API trong `lib/data/api/`), không có thì chạy bằng dữ liệu mẫu (`FakeBookingRepository`). Lệnh tạo dùng để tham khảo, không cần chạy lại:

```powershell
flutter create --org vn.ota --project-name customer_app --platforms android,ios customer_app
```

```powershell
flutter create --org vn.ota --project-name partner_app --platforms android,ios,web partner_app
```

- `customer_app`: app Khách (tìm phòng gần, đặt theo giờ, thanh toán, đặt ẩn danh).
- `partner_app`: app Đối tác / lễ tân (nhận đơn, chuông, tồn phòng, PMS mini). Có thêm `web` để chạy trên tablet hoặc trình duyệt ở quầy.

Gợi ý: đổi `vn.ota` thành tên miền thật của công ty trước khi đưa lên store, vì mã định danh app (package name) rất khó đổi sau đó.
