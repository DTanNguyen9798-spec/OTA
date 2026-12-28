# Bật thông báo đơn mới qua Firebase (FCM)

Mục đích: app Lễ tân **đang đóng** vẫn hiện thông báo "Có đơn mới". Thiếu các file dưới đây thì app và máy chủ vẫn chạy bình thường, chỉ không có thông báo đẩy (chỉ còn chuông khi app mở; tin nhắn dự phòng sau 60 giây hiện chưa bật).

Cần 2 file, **cả hai đều không được commit lên git** (đã chặn trong `.gitignore`):

| File | Dùng cho | Đặt ở đâu |
|---|---|---|
| `google-services.json` | App Lễ tân (Android) | `apps/partner_app/android/app/google-services.json` |
| Khoá tài khoản dịch vụ (`...-firebase-adminsdk-....json`) | Máy chủ gửi thông báo | `backend/secrets/fcm-service-account.json` (hoặc thư mục bất kỳ ngoài repo) |

## Bước 1. Tạo Firebase project

1. Vào https://console.firebase.google.com, đăng nhập Google, bấm **Create a project** (Tạo dự án).
2. Đặt tên, ví dụ `ota-le-tan`. Google Analytics: **tắt** (không cần).
3. Firebase Cloud Messaging miễn phí, không cần gói trả tiền.

## Bước 2. Thêm app Android, tải `google-services.json`

1. Trong project, bấm biểu tượng **Android** (Add app).
2. **Android package name**: `vn.omegav.letan` (phải đúng y hệt). Tên hiển thị tuỳ ý. Bỏ qua SHA-1.
3. Bấm **Register app**, rồi **Download google-services.json**.
4. Chép file vào `apps/partner_app/android/app/google-services.json`.
5. Các bước "Add Firebase SDK" còn lại trên trang: **bỏ qua**, code đã làm sẵn.
6. Build lại app: `flutter build apk --dart-define=API_BASE_URL=https://<địa chỉ máy chủ>` (API nằm dưới `/api/` thì thêm `/api/`) (hoặc `flutter run` với cùng tham số). Bản `build apk` chỉ nhận địa chỉ **https**: thiếu hoặc điền `http://` thì app dừng ở câu chưa cấu hình máy chủ. Lần đầu mở app sẽ hỏi quyền thông báo: chọn **Cho phép**.

iPhone: cần thêm app iOS, tải `GoogleService-Info.plist` vào `apps/partner_app/ios/Runner/`, và tải khoá APNs của Apple lên Firebase. Chỉ làm được trên máy Mac hoặc Codemagic, để sau.

## Bước 3. Tạo khoá cho máy chủ

1. Trong Firebase, bấm bánh răng **Project settings** → tab **Service accounts**.
2. Bấm **Generate new private key** → **Generate key**. Trình duyệt tải về một file JSON.
3. Đổi tên thành `fcm-service-account.json`, đặt vào `backend/secrets/` (tạo thư mục nếu chưa có). Trên máy chủ thật, đặt ngoài thư mục code và chỉ tài khoản chạy backend đọc được.
4. Thêm vào `backend/.env`:
   ```
   FCM_SERVICE_ACCOUNT_FILE=secrets/fcm-service-account.json
   ```
5. Khởi động lại backend (`npm run start:dev` tự nạp `backend/.env`; PowerShell chặn npm thì dùng `npm.cmd`). Log có dòng `Bao don qua FCM: bat` là xong. Nếu thấy `Tat bao don qua FCM: ...` thì đọc lý do trong dòng đó (thiếu biến, sai đường dẫn, sai loại file).

**Lưu ý an toàn:** file khoá này cho phép gửi thông báo tới mọi máy cài app. Không gửi qua chat/email, không commit. Lộ khoá thì vào lại tab Service accounts, xoá khoá cũ (Manage service account permissions → Keys) và tạo khoá mới.

## Bước 4. Thử

1. Đăng nhập app Lễ tân bằng tài khoản lễ tân, chủ hoặc quản lý (kế toán không nhận đơn), rồi **tắt app** (vuốt khỏi danh sách app đang chạy).
2. Đặt thử một phòng từ app Khách.
3. Điện thoại hiện "Có đơn mới". Bấm vào thì app mở thẳng tab **Đơn**.

Thử bằng **điện thoại thật**: máy ảo (emulator) không có Google Play Services thì có thể không nhận được thông báo, dùng image có biểu tượng Google Play.

Không thấy thông báo: kiểm tra quyền thông báo của app trong Cài đặt điện thoại, chế độ tiết kiệm pin (một số máy Xiaomi, Oppo chặn app chạy nền; vào cài đặt pin cho app Lễ tân chọn "Không giới hạn"), và log backend.

## Ghi chú

- Thông báo chỉ có chữ "Có đơn mới" và mã nội bộ của đơn, **không có** tên, số điện thoại, biệt danh khách.
- Máy nhận thông báo theo **phiên đăng nhập**: đăng xuất, bị khoá tài khoản, đổi vai trò hoặc phiên hết hạn (12 giờ) thì máy thôi nhận. Ca sau đăng nhập lại là nhận tiếp.
- Đơn chỉ báo một lần lúc vừa tới. Đơn đã có người nhận thì không báo.
