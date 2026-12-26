# App lễ tân (`partner_app`)

Màn hình quầy: đăng nhập nhân viên, sơ đồ phòng, danh sách đơn, check-in/check-out, khách vãng lai, thêm giờ, chuyển phòng, xác nhận/huỷ đơn, nhập đơn kênh, giá phòng, nhân viên, nhật ký, cài đặt khách sạn, hồ sơ lưu trú, duyệt chuyển khoản, đối soát và báo cáo kênh, báo cáo ngày, kết ca, khai lưu trú, tra khách cũ, khoá phòng và số mở bán trên app Khách. Dữ liệu lấy từ backend. Đơn mới được báo qua WebSocket `/front-desk`; app vẫn tự tải lại mỗi 20 giây phòng khi kênh đứt. Chuông reo cho mọi đơn máy chủ đang chờ nhận (`ack.status = waiting`), kể cả đơn tới lúc mất mạng, và tắt ở mọi máy khi một người bấm "Nhận đơn".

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

Nút **Bán trên app**, **Nhập đơn kênh**, **Tra khách cũ**, **Khai lưu trú**, **Nhân viên**, **Duyệt chuyển khoản**, **Đối soát và báo cáo kênh** và **Nhật ký thao tác** chỉ hiện khi tài khoản có quyền (theo `home_shell.dart`). Nút **Cài đặt khách sạn**, **Bảng giá phòng** và **Hồ sơ lưu trú** (trong chi tiết đơn) luôn hiện theo trạng thái; máy chủ chặn quyền thật.

- **Cài đặt khách sạn** (`hotel_settings_screen.dart`, nút `tune`): quy tắc nhận khách, phút dọn phòng và ẩn danh thông tin khách mọi nhân viên xem được, chỉ chủ hoặc quản lý sửa. Phần số nhận tin và báo lại bằng tin nhắn chỉ hiện với chủ hoặc quản lý.
- **Bảng giá phòng** (`room_rates_screen.dart`, nút `sell_outlined`): giá từng hạng theo giờ, qua đêm và theo ngày. Chỉ chủ hoặc quản lý sửa. Trong màn này có **Giá riêng** (`rate_rules_screen.dart`): giá theo khung giờ, thứ, ngày lễ, chỉ áp cho giá app Khách.
- **Hạng phòng và phòng** (`room_setup_screen.dart`, khi có `canManageRooms`: chủ, quản lý): thêm hạng phòng và phòng, sửa tên hạng; phòng mới dùng được ngay, app Khách vẫn theo số phòng mở bán đã nhập. Chạm vào phòng để sửa mã, đổi hạng, ngừng hoặc bật lại (một hộp thoại, chỉ gửi trường đã đổi); hạng chỉ đổi được khi phòng chưa từng có lượt ở, không đang khoá bán app và hạng cũ còn đủ phòng cho đơn.
- **Sơ đồ giờ** (`room_timeline.dart`): chạm ô trống ở khối hiện tại để nhận khách vãng lai, khối sau này để nhập đơn kênh điền sẵn giờ và hạng; hàng sọc chéo là phòng đang khoá trên app.
- **Nhắc đóng kênh** (`channel_close_notice.dart`): ngưỡng theo kênh đặt ở Cài đặt khách sạn; màn chính nhắc khi hạng còn ít phòng. App không tự đóng kênh.
- **Nhân viên** (`staff_screen.dart`, nút `badge_outlined`, khi có `canManageStaff`): thêm, sửa tên và vai trò, đặt lại mật khẩu tạm, đăng xuất mọi máy, khoá hoặc mở khoá tài khoản, cấp hoặc thu quyền duyệt riêng.
- **Nhật ký thao tác** (`audit_log_screen.dart`, nút `history`, khi có `canViewAuditLog`): xem nhật ký, tải thêm từng trang.
- **Hồ sơ lưu trú** (`stay_guests_dialog.dart`, nút "Hồ sơ lưu trú" trong chi tiết đơn): hiện cho lượt chưa huỷ và chưa không đến. Nhập và xem hồ sơ khai lưu trú của từng khách trong một lượt ở. Danh sách không hiện dữ liệu khách; bấm "Xem" mới tải hồ sơ đầy đủ.
- **Nhập đơn kênh** (`channel_booking_dialog.dart`, nút `post_add`, khi có `receivesBookings`: chủ, quản lý, lễ tân): tạo đơn từ kênh tại quầy, giữ chỗ rồi xác nhận.
- **Bán trên app** (`room_sales_screen.dart`, nút `storefront_outlined`, khi có `canManageRoomSales`: chủ, quản lý, lễ tân): khoá tạm từng phòng để app Khách không bán, và nhập số phòng mở bán theo hạng. Chấm nhắc trên nút khi còn hạng chưa nhập số mở bán hôm nay. Dữ liệu dùng chung với lời nhắc ở màn chính (`room_sales_store.dart`).
- **Tra khách cũ** (`guest_lookup_screen.dart`, nút `person_search`, khi có `canLookupPastGuests`): tra theo số giấy tờ, điện thoại hoặc biệt danh; kết quả hiện ngày ở gần nhất kèm năm. Kết quả chỉ giữ trên màn này, không lưu, không ghi log; hồ sơ khách cũ chỉ đọc; đơn đang ẩn danh không mở được hồ sơ.
- **Khai lưu trú** (`stay_declaration_screen.dart`, nút `assignment_ind_outlined`, khi có `canDeclareStays`): danh sách đơn còn thiếu khai lưu trú theo phòng. App không gửi gì đi; quầy khai ở nơi khác rồi bấm "Đánh dấu đã khai". Bấm "Hồ sơ" mới mở hồ sơ của phòng đó.
- **Duyệt chuyển khoản** (`payment_review_screen.dart`, nút `fact_check_outlined`, khi có `canApprovePayments`): hàng chờ duyệt tiền chuyển khoản theo `docs/nghiep-vu-khach-san.md` mục 3. Người duyệt nhập số tiền thực nhận; kết quả (Đã khớp, Lệch tiền, Chưa thấy tiền) suy từ số, hoặc chọn "Không nhận tiền – Đã hủy booking". Lệnh không rõ kết quả thì gửi lại đúng mã; khi còn lượt treo hoặc lần tải gần nhất hỏng thì khoá duyệt mới.
- **Kết ca** (`cash_shift_screen.dart`, khi có `canCloseCashShifts`: chủ, quản lý, lễ tân): tiền mặt và khoản chi của két đang mở, nhập tiền đầu ca và tiền đếm được để kết. **Phiếu kết ca** (khi có `canViewCashShifts`: chủ, quản lý): xem lại phiếu cũ và từng khoản.
- **Báo cáo ngày** (`daily_report_screen.dart`, khi có `canViewSettlements`: chủ, quản lý, kế toán): lượt vào/ra, tiền thu, huỷ, không đến theo ngày 00:00–24:00; chỉ đọc.
- **Đối soát và báo cáo kênh** (`settlement_screen.dart` và `channel_report_screen.dart`, nút `account_balance_outlined`, khi có `canViewSettlements`): báo cáo đối soát G2J theo kỳ nửa tháng và báo cáo tổng theo kênh của một tháng. Số do máy chủ tính, app không cộng hay sửa. Bấm một dòng thì mở đơn đó, kể cả đơn cũ không còn trong danh sách của quầy (`GET /bookings/:id`, `FrontDeskStore.openBooking`); đóng đơn thì số đối soát tải lại. Đơn mở kiểu này không vào danh sách đơn, số đếm hay chuông. Kế toán không xem được đơn nên chỉ mở phần giá và khoản thu, chỉ đọc. Có khoá kỳ đối soát (Chủ, Kế toán khoá, chỉ Chủ mở khoá).
- **Cần xem tay** (`inbound_emails_screen.dart`, khi có `canApproveChannelBookings`): thư của kênh máy chủ chưa tự xử lý được; màn chính nhắc số thư đang chờ. Chủ có thêm nút "Đọc thư gốc" (chữ thô, mỗi lần mở máy chủ ghi nhật ký).
- **Đơn nhận trễ theo lễ tân** (mở từ màn Cài đặt khách sạn, Chủ và Quản lý): đơn được nhận sau hơn 60 giây, theo người nhận (không gồm đơn chưa ai nhận, đơn huỷ hoặc hết hạn).

## Chưa có

- Khoá Firebase để báo đơn qua FCM khi app đã đóng (code đã có, chưa có khoá thì không gửi được, xem `../../docs/huong-dan-firebase.md`).
- Đơn đã xong chỉ giữ trong 24 giờ gần nhất.
