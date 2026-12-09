# Ứng dụng di động (Flutter)

Chưa tạo vì máy chưa cài Flutter. Sau khi cài Flutter và chạy `flutter doctor` không còn lỗi, mở PowerShell tại thư mục `D:\Code\OTA\apps` và chạy:

```powershell
flutter create --org vn.ota --project-name customer_app --platforms android,ios customer_app
```

```powershell
flutter create --org vn.ota --project-name partner_app --platforms android,ios,web partner_app
```

- `customer_app`: app Khách (tìm phòng gần, đặt theo giờ, thanh toán, đặt ẩn danh).
- `partner_app`: app Đối tác / lễ tân (nhận đơn, chuông, tồn phòng, PMS mini). Có thêm `web` để chạy trên tablet hoặc trình duyệt ở quầy.

Gợi ý: đổi `vn.ota` thành tên miền thật của công ty trước khi tạo, vì mã định danh app (package name) rất khó đổi sau khi đã lên store.
