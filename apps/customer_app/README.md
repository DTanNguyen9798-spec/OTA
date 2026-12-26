# customer_app (Ngơi)

App Khách: tìm và đặt phòng theo giờ. Có `API_BASE_URL` thì gọi backend (`/public/...`), không có thì chạy bằng dữ liệu mẫu trong bộ nhớ.

## Cấu trúc
- `lib/domain/`: model, quy tắc khung giờ (`stay_window.dart`), kiểm biệt danh, lỗi.
- `lib/data/`: `BookingRepository` (interface) và `FakeBookingRepository` (bản giả trong bộ nhớ).
- `lib/data/api/`: `ApiBookingRepository` (bản nối backend), `ApiClient` (HTTP/JSON, đổi lỗi sang lỗi của app)
  và địa chỉ máy chủ. `main.dart` chọn bản nối API khi có `API_BASE_URL`.
- `lib/core/clock.dart`: đồng hồ đưa từ ngoài vào, test điều khiển được thời gian.
- `lib/screens/`, `lib/ui/`: màn hình, theme, widget dùng chung.

## Nối backend
API: mục "API cho khách" trong `docs/nghiep-vu-khach-san.md`.
- **Khách không có tài khoản.** Đơn gắn với mã ẩn danh theo máy (`device_key.dart`, 32 byte ngẫu nhiên trong
  Keystore/Keychain, gửi ở header `x-device-key`; tìm phòng cũng gửi để phòng máy này đang giữ không hiện là hết,
  kho mã máy lỗi thì tìm không kèm mã). Đổi máy hoặc xoá app là mất "Đơn của tôi"; app nói rõ điều này
  ở màn "Đơn của tôi" và ngay sau khi đặt. Chưa có cách khôi phục.
- Không log gì. Mã máy chỉ nằm trong header, biệt danh chỉ nằm trong thân lời gọi xác nhận; lỗi ném ra không kèm hai thứ này.
- Hạng phòng là `RoomType` (`roomTypeId` + tên do khách sạn đặt). `stayType` là `hour`/`night`/`day`.
- **Giờ theo khách sạn (+07:00), không theo múi giờ của máy** (`lib/core/hotel_time.dart`): đồng hồ, khung giờ và chữ hiện ra
  đều là giờ treo tường của khách sạn; gửi đi kèm `+07:00` (`hotelIso`), nhận về đổi sang giờ khách sạn.
- Giá có thể `null` (hạng chưa có dòng giá trong `room_type_rates`, hoặc `fromPriceVnd` khi các hạng còn phòng, hết sạch phòng thì mọi hạng, đều chưa có giá) và khoảng cách `null` (backend chưa có toạ độ khách sạn): app hiện "Chưa có giá" và bỏ khoảng cách, không đoán.
- Địa chỉ, toạ độ, số điện thoại khách sạn có thể `null` (chưa nhập, hoặc backend cũ không trả): app ẩn dòng địa chỉ,
  nút Chỉ đường, nút Gọi tương ứng. Nút Gọi mở `tel:`; máy không mở được thì hiện số để chép (`lib/widgets/external_link_button.dart`).
- Chữ "giá mẫu", "dữ liệu mẫu" chỉ hiện khi chạy bản giả (`BookingRepository.isSample`).
- Đếm ngược giữ chỗ tính theo `expiresAt - serverTime` từ lúc nhận phản hồi, nên giờ máy lệch không sai.
- `errorCode` của backend đổi sang lỗi của app (`sold_out`, `invalid_window`, `hold_expired`, `invalid_nickname`,
  `not_cancellable`, `hotel_not_found`, `booking_restricted`, `verification_required`, `verification_unavailable`).
  Mã khác (vd. `too_many_bookings`) thì hiện nguyên câu của máy chủ. Ba mã cuối chỉ đến từ giữ chỗ: chặn đặt mới thì mời khách liên hệ khách sạn; cần OTP/cọc thì báo rõ cần gì và app
  chưa hỗ trợ bước này (chưa có luồng OTP/cọc, app chưa gửi `x-guest-verification`); 503 thì mời thử lại.
- Xác nhận gọi lại được (backend trả đơn đã có). Đã gửi xác nhận mà không có phản hồi rõ (mất mạng, 5xx, hoặc 2xx mà
  đọc không được; `outcomeUnknown`) thì app **không bao giờ nhả chỗ đó**, báo "Đơn của tôi" tải lại, và nếu giữ chỗ hết giờ thì nhắc khách xem "Đơn của tôi" trước khi đặt lại.
  Lỗi 4xx (400, 401, 409, 422, 429...) là máy chủ đã từ chối: biết chắc chưa thành đơn. Kể cả khi phản hồi
  đọc không được, xác nhận và huỷ vẫn báo "Đơn của tôi" tải lại.
- Biệt danh: chặn ký tự điều khiển và chuỗi giống số điện thoại ngay trên máy, trước khi gửi.
- Kho mã máy lỗi thành `DeviceKeyException`, không kèm lỗi gốc. Đơn sai dạng trong "Đơn của tôi" bị bỏ qua,
  các đơn khác vẫn hiện.
- Ô chọn giờ ở màn tìm dùng mức rộng nhất của các khách sạn đã tải (`BookingRules.widest`), không thấp hơn mặc định.
- Đơn có trạng thái đơn (`confirmed`/`cancelled`) và lượt ở (`reserved`, `checked_in`, `checked_out`, `cancelled`,
  `no_show`). Huỷ được khi chưa nhận phòng và chưa qua giờ ra, như backend.

## Khu vực
Khách chọn khu vực bằng tay ở màn tìm; app không dùng vị trí thật. Bản nối API lấy danh sách từ `GET /public/areas` và tìm khách sạn theo `areaId`; bản giả dùng `sampleAreas` trong `lib/data/sample_data.dart`.

## Địa chỉ API
Truyền qua `--dart-define`, không ghi cứng trong code:
```
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000
```
`10.0.2.2` là máy dev nhìn từ máy ảo Android. Chỉ bản debug cho gọi http không mã hoá.
**Bản release bắt buộc có `API_BASE_URL` và phải là https** (mã máy đi trong header); thiếu hoặc http thì app dừng ngay lúc mở.

## Chạy và kiểm tra
```
flutter run
dart format lib test
flutter analyze
flutter test
```
Test dùng màn hình 360 px, chữ 1.3 lần để bắt lỗi tràn chữ. `api_booking_repository_test.dart` thử bản nối API
bằng máy chủ giả (`MockClient` của gói `http`), không cần backend.

## Giao diện và chuyển động
- `lib/ui/motion.dart`: nhịp khoảng cách (`Space`), chuyển màn mờ + trượt, skeleton khi tải, `Pressable` (thu nhẹ khi chạm), dấu tích đặt thành công.
- `lib/ui/room_photo.dart`: vùng ảnh của thẻ. Backend chưa có ảnh nên đang hiện gradient + biểu tượng; khi có URL chỉ cần truyền `imageUrl` (có `Hero` khi có ảnh). Model và API client đã có `imageUrl`, chờ backend trả về.
- Tôn trọng `MediaQuery.disableAnimationsOf`: tắt chuyển màn, skeleton đứng yên, không hiệu ứng vào thẻ/đếm ngược/dấu tích.
- Kéo để tải lại ở tìm phòng, chi tiết khách sạn và Đơn của tôi.

## Còn thiếu
- Đã thử với backend thật trên máy dev (14/12/2026, qua `flutter test`), chưa chạy trên máy ảo hay máy thật.
- Múi giờ khách sạn cố định +07:00 (mọi khách sạn ở TP.HCM). Backend chưa trả múi giờ từng khách sạn.
- Mức mặc định của ô chọn giờ lấy từ `GET /public/rules`; backend cũ chưa có route hoặc mất mạng thì app dùng mức ghi cứng `BookingRules()` (trùng `DEFAULT_BOOKING_RULES`).
- App đọc `areaName` của đơn từ backend (có thể `null`: máy chủ cũ không trả, hoặc khách sạn chưa gán khu vực). Khi `null` thì chi tiết đơn ẩn dòng "Khu vực"; khi có thì hiện.
