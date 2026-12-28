# Hàng chờ OTA

Chỉ ghi việc còn sống (`LUAT.md` mục 6). Chuyển từ nhánh `cloud/ban-giao` sang `main` ngày 23/12/2026.

**Từ 23/12:** câu chưa có `TL:` và không có `TREO:` thì phiên tự động làm theo khuyến nghị, kể cả câu ghi "chưa tự làm" (`LUAT.md` mục 1). Bạn ghi `TL:` lúc nào cũng được để đổi.

## Chờ bạn
### 39. Hồ sơ lưu trú của khách giữ bao lâu, và ai được xoá hồ sơ nhập nhầm? (ghi 22/12, trả lời lại trong app)
- TL: Đồng ý đề xuất: làm nút xoá trước, đặt thời hạn giữ sau khi hỏi quy định (22/12, bạn trả lời trong app)

### 35. Nhắc quầy khi chạm hạn mức tin nhắn và cách bật/tắt báo lại (ghi 22/12, trả lời lại trong app)
- TL: Đồng ý đề xuất: chờ tới khi chọn được nhà cung cấp tin nhắn (22/12, bạn trả lời trong app)

### 63. Đơn ẩn danh có được xem hồ sơ lưu trú (họ tên, giấy tờ, SĐT) từ màn tra khách cũ không? (ghi 19/12 14:50)
- Hiện giờ: máy chủ vẫn trả danh sách hồ sơ và cho xem hồ sơ khi đơn đang ẩn danh (code có sẵn trên main). Nhánh tra cứu đã ẩn nút ở app, nhưng ai gọi thẳng API vẫn xem được. CLAUDE.md ghi ẩn danh bật thì khách sạn chỉ thấy mã đơn, mã check-in, biệt danh; docs mục 5 lại ghi hồ sơ lưu trú không bị ẩn danh chặn. Hai tài liệu mâu thuẫn.
- A: chặn ở máy chủ khi ẩn danh (theo CLAUDE.md). B: giữ như docs mục 5, chỉ chặn ở app.
- Khuyến nghị: A (dữ liệu cá nhân của khách). Đã tự chọn A cho lượt sau, nếu chưa có TL sau 2 phút. Muốn B thì ghi "TL: B".
- TL: TL: B (22/12, bạn trả lời trong app)

### 64. Khi ẩn danh bật, lễ tân có được xem hồ sơ lưu trú của khách đang ở không? (ghi 19/12 14:55)
- Hiện giờ: máy chủ chặn xem hồ sơ (404) khi ẩn danh bật, cho cả khách đang ở lẫn khách cũ. Nhánh tra khách cũ đang chờ việc này. Hai tài liệu mâu thuẫn: CLAUDE.md ghi ẩn danh bật thì khách sạn chỉ thấy mã đơn, mã check-in, biệt danh; docs mục 5 cho lễ tân nhập và xem hồ sơ lúc check-in trong vùng có ghi nhật ký.
- A: chỉ chặn khi mở hồ sơ khách cũ, lễ tân vẫn xem được khách đang ở. B: chặn mọi lượt như hiện giờ.
- Khuyến nghị: B, vì đây là dữ liệu cá nhân và CLAUDE.md là quy tắc cao hơn. Đã tự chọn B cho nhánh tra khách cũ: chỉ sửa test, không nới máy chủ. Muốn A thì ghi "TL: A".
- TL: A: chỉ chặn khi mở hồ sơ khách cũ, lễ tân vẫn xem được khách đang ở (21/12, chủ dự án cho phép tự chọn): TL: Đồng ý (22/12, bạn trả lời trong app)

### 65. GitHub không chạy CI: lỗi thanh toán tài khoản (ghi 21/12 14:50)
- Cập nhật 26/12: CI chạy lại được, 4 job xanh ở PR 406. Không cần làm gì thêm; vẫn kiểm trên máy trước khi gộp.
- TL: chạy trên máy, không chờ CI GitHub (21/12, chủ dự án chấp nhận)
- Hiện giờ: job `backend` của PR #173 và #174 thất bại trong vài giây, log báo GitHub không khởi động job vì thanh toán gần đây thất bại hoặc hết hạn mức chi tiêu. Không phải lỗi code. Không merge được PR nào cần CI xanh.
- Việc bạn làm: GitHub > Settings > Billing & plans, xử lý khoản lỗi hoặc tăng hạn mức. Sau đó chạy `gh run rerun 50746880553` (hoặc đẩy lại nhánh).
- Thông báo đẩy không gửi được (Remote Control không hoạt động).

### 66. Chủ có được xoá hồ sơ khách cũ của đơn đang ẩn danh không? (ghi 22/12 08:40)
- Hiện giờ: khi ẩn danh bật, xem, sửa, khai hồ sơ khách cũ đều trả 404; riêng xoá (nếu biết mã hồ sơ) vẫn chạy được, trả 204 hoặc 409. Không lộ thông tin, nhưng không nhất quán.
- A: xoá cũng trả 404 như xem. B: giữ như hiện giờ.
- Khuyến nghị: A (dữ liệu cá nhân). Đã tự chọn A cho PR #188 nếu chưa có TL sau 2 phút. Muốn B thì ghi "TL: B".
- TL: Đã tự chọn A cho PR #188 nếu chưa có TL sau 2 phút: TL: Đồng ý chọn A (22/12, bạn trả lời trong app)

### 67. Đơn ẩn danh ở màn tra khách cũ: hai câu trả lời của bạn trái nhau, giữ cách nào? (ghi 22/12 tối)
- Hiện giờ: khi ẩn danh bật, máy chủ chặn mở hồ sơ khách cũ (lễ tân vẫn xem được khách đang ở). Câu 63 bạn ghi "TL: B" (chỉ ẩn nút ở app, máy chủ không chặn), còn câu 64 và 66 bạn đồng ý chặn ở máy chủ.
- A: giữ chặn ở máy chủ như hiện giờ. B: mở lại, chỉ ẩn nút ở app (ai gọi thẳng máy chủ vẫn xem được).
- Khuyến nghị: A (dữ liệu cá nhân). Đã giữ A, không đổi gì. Muốn B thì ghi "TL: B".
- TL: A (23/12, chủ dự án chốt trong chat; thay "TL: B" của câu 63)

### 69. Kênh mà Chủ chưa chỉnh có được đánh dấu "không hoàn tiền" không? (ghi 22/12 tối)
- Hiện giờ: Chủ đã tắt được từng kênh. Kênh chưa chỉnh (kể cả kênh thêm sau) mặc định ĐƯỢC đánh dấu, như trước khi có công tắc. Lễ tân nay cũng đánh dấu được.
- A: giữ mặc định được đánh dấu. B: mặc định tắt, Chủ bật kênh nào mới đánh dấu được kênh đó (an toàn hơn về tiền, nhưng trước khi Chủ bật thì quầy không đánh dấu được gì).
- Khuyến nghị: A (không làm quầy đổi cách làm đột ngột). Đã tự chọn A. Muốn B thì ghi "TL: B".
- TL: A (23/12, chủ dự án chốt trong chat)

### 80. Quầy bấm trả phòng muộn thì đơn tính vào kỳ đối soát nào? (ghi 23/12)
- Hiện giờ: kỳ đối soát của đơn đã trả phòng tính theo giờ quầy bấm trả. Khách ra ngày 15 mà quầy bấm ngày 16 thì đơn sang kỳ sau; sửa giờ lượt đã đóng không đổi được kỳ.
- A: giữ như hiện giờ. B: cho Chủ, Quản lý sửa giờ trả thực tế (có ghi lịch sử, kỳ đã khoá thì chặn).
- Khuyến nghị: A, vì đây là đụng tiền và chưa rõ khách sạn muốn tính theo giờ nào. Đã tự chọn A, không đổi code. Muốn B thì ghi "TL: B".
- TL: A (23/12, chủ dự án chốt trong chat: giữ cách tính hiện tại)

### 94. App Khách có nhớ biệt danh trên máy để điền sẵn không? (ghi 24/12)
- Lợi: đặt lần sau đỡ gõ. Hại: người khác cầm máy thấy biệt danh cũ.
- A: không nhớ (như hiện giờ). B: nhớ, có nút xoá.
- Khuyến nghị: A (riêng tư).
- TL: A (25/12, chủ dự án chốt trong chat)

### Việc chỉ bạn làm được (không gấp, làm khi sẵn sàng)
- Chọn nhà cung cấp tin nhắn: mã OTP chống đặt ảo (câu 6) và tin Zalo báo lại sau 60 giây, nền tảng trả tiền (câu 4). Cảnh báo hết hạn mức tin (câu 35) chờ theo.
- Đặt khoá Firebase và thử máy thật: docs/huong-dan-firebase.md. Thử app Khách trên điện thoại thật.
  TL: Không có điện thoại thật, nên chỉ có thể dùng giả lập thôi, m tự chạy xem giải lập nào là tốt nhất rồi tự chạy luôn đi. (22/12, bạn trả lời trong app)
- Thử chuông bản web app Lễ tân trên Chrome thật: để tab ẩn hơn 5 phút rồi đặt một đơn, xem chuông có kêu ngay không (chưa kiểm được trên cloud; Chrome có thể làm chậm bộ đếm giờ của tab ẩn tới khoảng 1 phút).
- **Khoá ký app Android, nên làm trước khi phát app cho người dùng đầu tiên.** Hiện bản phát hành của cả hai app ký bằng khoá debug tự sinh trên máy build: mất khoá là bản mới không cài đè được, và Google Play không nhận. Trên máy Windows: tạo khoá bằng `keytool -genkeypair -v -keystore <file .jks> -keyalg RSA -keysize 2048 -validity 10000 -alias omegav`, ghi vào `android/key.properties` của từng app (đã chặn commit), cất một bản chỗ khác. Phần gradle đọc `key.properties` chưa viết vì cloud không build được APK để thử; làm trên máy theo https://docs.flutter.dev/deployment/android. Đổi khoá sau khi đã phát thì mọi người phải gỡ app cài lại.
- Trước khi dùng bản mới: chạy các migration chưa chạy (`npm run db:migrate`) (mới nhất 24/12 tối: `1798020000000`, `1798030000000`; 25/12: `1798040000000`, `1798050000000`, `1798060000000`, `1798070000000`, `1798080000000`; 26/12: `1798090000000`, `1798100000000`), rồi mở máy chủ mới, rồi mới cập nhật app Đối tác và web quản trị; nhập số điện thoại khách sạn ở web quản trị thì app Khách mới có nút Gọi; đặt máy chủ sau reverse proxy thì khai TRUST_PROXY (backend/.env.example).
  TL: Tự đề xuất rồi làm việc đi. (22/12, bạn trả lời trong app)

## Đã tự chọn (không cần trả lời, muốn đổi thì ghi "TL:" ngay sau dòng)
- 37. Đổi hạng phòng thì giữ giá đã báo, quầy tự thu chênh.
  TL: Giữ như đang làm (24/12, chủ dự án chốt trong chat)
- 38. Chỗ giữ hết hạn thì cho dùng lại cọc cho chỗ giữ mới của cùng máy.
  TL: Giữ như đang làm (24/12, chủ dự án chốt trong chat)
- 29. Khách ở quá giờ: coi phòng còn bận, giữ thêm từng khối 30 phút tới khi quầy bấm trả.
  TL: Giữ như đang làm (24/12, chủ dự án chốt trong chat)
- 68. Khoá kỳ đối soát: theo từng kênh, dài theo kỳ trong điều khoản kênh (chưa khai thì nửa tháng). Chủ, Kế toán khoá; chỉ Chủ mở khoá, phải ghi lý do. Còn đơn chưa kết thúc thì chưa khoá được. Đổi ở staff.policy.ts và session.dart.
- 70. Khách sạn tự huỷ đơn kênh thì kênh không còn nợ (kể cả đơn không hoàn tiền), trừ khi còn giữ tiền khách thì để người xem. Quầy chọn bên huỷ lúc huỷ, sửa lại được.
- 71. Đơn Zalo, Facebook không hoàn tiền mà khách huỷ hay không đến, chưa thu đồng nào: không tính doanh thu. Thu một phần thì vẫn tính cả giá trị đơn.
- 73. Mật khẩu tạm gần nhất không do Chủ đặt thì Chủ phải đặt lại rồi mới cấp quyền duyệt được; app làm liền một lượt. Quyền đã cấp từ trước vẫn giữ.
- 75. Một máy có tối đa 3 đơn chưa nhận phòng trên toàn hệ thống. Đổi bằng `GUEST_MAX_UPCOMING_BOOKINGS`, 0 là tắt.
- 76. Sai mật khẩu 5 lần chỉ khoá địa chỉ mạng đang gõ sai; 30 lần cộng mọi nơi trong 15 phút thì khoá cả tài khoản. Đổi ở `auth.service.ts`.
- 73 (thêm). Nâng nhân viên lên Quản lý, Kế toán, Chủ cũng đòi Chủ đặt lại mật khẩu trước. Đổi ở `staff.service.ts`.
- 53 (phần xem). Đơn nhận trễ rồi bị huỷ sau đó không tính vào KPI của lễ tân, theo TL "đơn huỷ không tính". Đổi ở `late-acks.ts`.
- App Khách: hết khung đặt được trong hạn thì hiện khung đầu của ngày kế tiếp, không cho đặt, thay vì báo lỗi. Đổi ở `stay_window.dart`.
- Toạ độ khách sạn: chỉ quản trị toàn hệ thống nhập, ở web quản trị (giống toạ độ tâm khu vực); Chủ khách sạn chưa tự nhập được.
- 11. "Admin" duyệt tiền = Chủ khách sạn, Chủ cấp quyền cho người khác được.
- 12. Khách sạn chỉ thấy đủ thông tin khách khi cả hai nút ẩn danh đều tắt.
- 13. Khu vực chưa phân cấp thành phố/quận, làm khi có thành phố thứ hai.
- 14. Chưa chạy 2 bản backend cùng lúc; khi cần thì dùng PostgreSQL báo tin, không thêm Redis.
  TL: Đồng ý (22/12, bạn trả lời trong app)
- 27. Không cho đổi mã kênh sau khi tạo; cho tắt kênh dù còn đơn. Kênh nhắn tin mới đối soát giống Zalo/Facebook (chủ dự án chốt 24/12/2026, việc ở "Sẵn sàng").
  TL: Giữ như đang làm (24/12, chủ dự án chốt trong chat)

- 51. Duyệt chuyển khoản: hoàn bằng tiền mặt không đổi số phải nhận; chọn "Không nhận tiền, đã huỷ đơn" không tự huỷ đơn; chỉ người có quyền duyệt xem được hàng chờ.
- 52. Đơn không hoàn tiền: chỉ Chủ, Quản lý đánh dấu hoặc bỏ; không áp cho đơn app Khách và khách vãng lai. Đổi trên đơn cũ làm đổi số đối soát (chưa có khoá kỳ).
  TL: : Đơn không hoàn tiền: Chủ, Quản lý và lễ tân được đánh dấu hoặc bỏ đánh dấu, mọi thay đổi ghi lịch sử; áp dụng theo danh sách nền tảng Chủ bật ở trang quản trị. sửa đơn thuộc kỳ đã đối soát thì cảnh báo và ghi lịch sử, chặn khi đã có khoá kỳ. (22/12, bạn trả lời trong app)
- 53. Số đo nhận đơn trong 60 giây: chỉ Chủ, Quản lý xem.
  TL: Số đo nhận đơn trong 60 giây chỉ Chủ và Quản lý xem, có tùy chỉnh, có tooltip giải thích khi đưa chuột vào tiêu đề tham số; đơn huỷ không tính; vẫn lưu bản ghi đơn nhận trễ theo lễ tân (chỉ mã đơn, mã lễ tân, thời gian) để đánh giá KPI hằng tháng. (22/12, bạn trả lời trong app)
- 54. Đơn nhiều phòng: hạng thiếu phòng thì app khoá nút Lưu chứ không tự bớt.
  TL: Giữ như đang làm (24/12, chủ dự án chốt trong chat)
- 55. Danh sách đơn: đơn quá giờ chỉ nằm ở nhóm "Chưa chốt", không còn ở "Sắp đến" hay "Đang ở".
  TL: Danh sách đơn: đơn quá giờ chỉ nằm ở nhóm "Chưa chốt", không còn ở "Sắp đến" hay "Đang ở". Đồng ý (22/12, bạn trả lời trong app)
- 56. Nhắc khách sắp hết giờ ở quầy: ngưỡng 15 phút (hằng endingSoonWithin trong front_desk_store.dart), chỉ nhắc trên màn hình, không gửi tin cho khách.
  TL: Nhắc khách sắp hết giờ ở quầy: ngưỡng 15 phút (hằng endingSoonWithin trong front_desk_store.dart), chỉ nhắc trên màn hình, không gửi tin cho khách. Đồng ý (22/12, bạn trả lời trong app)
- 57. Quyền mới (bảng mục 11 chưa có dòng): xem đối soát G2J = Chủ, Quản lý, Kế toán; sửa điều khoản kênh = quản trị toàn hệ thống; tra khách cũ = Chủ, Quản lý; đánh dấu khai lưu trú = Chủ, Quản lý, Lễ tân (khách đã trả phòng thì cần thêm quyền xem khách cũ). Đổi ở staff.policy.ts / platform.policy.ts và session.dart của app.
  TL: Quyền mới (bảng mục 11 chưa có dòng): xem đối soát G2J = Chủ, Quản lý, Kế toán; sửa điều khoản kênh = quản trị toàn hệ thống; tra khách cũ = Chủ, Quản lý; đánh dấu khai lưu trú = Chủ, Quản lý, Lễ tân (khách đã trả phòng thì cần thêm quyền xem khách cũ). Đổi ở staff.policy.ts / platform.policy.ts và session.dart của app. Đồng ý (22/12, bạn trả lời trong app)
- 58. Điều khoản kênh: chỉ thêm dòng có hiệu lực từ ngày mai, không sửa/xoá qua app; đơn ra từ ngày hiệu lực tính theo điều khoản mới, kể cả đơn đặt trước đó.
  TL: Điều khoản kênh: chỉ thêm dòng có hiệu lực từ ngày mai, không sửa/xoá qua app; đơn ra từ ngày hiệu lực tính theo điều khoản mới, kể cả đơn đặt trước đó.: Đồng ý (22/12, bạn trả lời trong app)
- 59. Khai lưu trú: chỉ ghi "đã khai" kèm hash hồ sơ lúc khai (chưa lưu bản chụp), chưa có nút gỡ, chưa đặt hạn khai hay nhắc trễ.
  TL: Khai lưu trú: chỉ ghi "đã khai" kèm hash hồ sơ lúc khai (chưa lưu bản chụp), chưa có nút gỡ, chưa đặt hạn khai hay nhắc trễ.: Đồng ý (22/12, bạn trả lời trong app)
- 60. Tra khách cũ chỉ khớp đúng số giấy tờ/SĐT/biệt danh, tối đa 5 đơn; lễ tân chưa dùng được.
  TL: Tra khách cũ chỉ khớp đúng số giấy tờ/SĐT/biệt danh, tối đa 5 đơn; lễ tân chưa dùng được. (22/12, bạn trả lời trong app)
- 77. App Khách gửi mã máy khi tìm phòng để máy đang giữ phòng cuối vẫn thấy phòng đó (chỉ băm để tra, không lưu, không log). Đổi ở `guest-catalog.controller.ts`.
- 78. App Lễ tân: bấm thông báo đơn mới khi ở màn khác thì hiện nút "Xem đơn mới", không tự đóng màn. Đổi ở `home_shell.dart`.
- 79. Đơn bị bỏ trước khi xác nhận (giữ chỗ rồi huỷ) không ghi được giá hay khoản thu nữa, vì tiền ghi vào đó không nằm trong báo cáo đối soát nào; khoản lỡ ghi vẫn hoàn/sửa được. Đổi ở `payment.service.ts`.
- Hạng không còn phòng hoạt động mà còn lượt Full Day: vẫn báo như hiện giờ (PR #172).
  TL: Vẫn báo, không ẩn (23/12, chủ dự án chốt trong chat)
- 80. App Lễ tân bù giờ theo máy chủ khi đồng hồ máy quầy lệch từ 1 phút, như app Khách; thêm gói `http_parser` (app Khách đã dùng). Đổi ở `apps/partner_app/lib/data/hotel_time.dart`.
- 81. Thư kênh: hàng "Cần xem tay" xếp thư mới trước (trước là cũ trước) để thư rác cũ không đẩy đơn mới khỏi giới hạn 200. Đổi ở `inbound-email.service.ts`.
- 82. App Đối tác: màn chính nhắc "N thư kênh cần xem tay" cho người có quyền duyệt đơn kênh, không kêu chuông. Đổi ở `home_shell.dart`.
- 83. Phiên đã lưu vẫn hết hạn theo giờ máy (máy lệch quá 12 giờ sẽ phải đăng nhập lại mỗi lần mở app). Giữ như thiết kế và test hiện có; muốn để máy chủ quyết thì đổi ở `session.dart` của app Lễ tân và web quản trị.
- 84. Sửa bảng giá phòng: giá đã bị người khác đổi từ lúc mở form thì báo và tải lại, không đè. App gửi thêm `expected`, nên đưa backend lên trước app Đối tác. Xoá giá cũng so giá đang thấy. Đổi ở `room-rates.service.ts`.
- 85. Đọc thư: Gmail không trả một thư sau 3 lần đọc riêng thì ghi dòng "không đọc được" ở hàng "Cần xem tay" của quản trị hệ thống rồi đọc tiếp (cần migration mới). Đổi ở `imap-mailbox.reader.ts`.
- 86. Kênh nhắn tin (cột `channels.is_messaging`): chỉ chọn lúc tạo kênh, không đổi sau, vì đổi sau làm lệch số đối soát của đơn cũ. Zalo, Facebook đặt sẵn, kênh có trước giữ nguyên. Muốn cho đổi thì bỏ chặn trong trigger `channels_guard` (migration mới) và thêm trường vào `updateChannelSchema`.
- 87. Đọc thư gốc (G12): khách sạn đang bật ẩn danh thì không đọc được (409), vì thư có tên và số điện thoại khách; mỗi lần xem ghi nhật ký. Ẩn danh mặc định bật. Đổi ở `inbound-email.service.ts` (`viewRaw`).
- 88. Đơn mới ở app Đối tác: ghim đầu danh sách ở mọi nhóm; có đơn mới thì tự đóng ngăn kéo. Đổi ở `booking_list.dart`, `home_shell.dart`.
- 89. Sơ đồ giờ: chạm ô trống ở khối 30 phút hiện tại mở nhận khách vãng lai, ở khối sau mở nhập đơn kênh (điền sẵn giờ và hạng, không giữ đúng phòng vì đơn kênh đặt theo hạng). Đổi ở `room_timeline.dart`.
- 90. Giới hạn tần suất route app Khách theo IP: nhả, xác nhận, huỷ 120/phút; danh sách 300/phút; giữ chỗ vẫn 20/phút (khách chung IP di động có thể chạm, theo dõi sau khi chạy thật). Đổi ở `guest.controller.ts`.
- 91. Nhập đơn (API) rơi vào kỳ đối soát đã qua thì hỏi xác nhận, kỳ khoá thì chặn. App Đối tác cho nhập khi giờ vào đã qua mà giờ ra chưa tới (câu 96), giờ ra đã qua thì vẫn chưa nhập bù được trong app; chốt không đến, huỷ, thu tiền của đơn chưa kết thúc chưa hỏi kỳ (kỳ khoá vẫn chặn).
- 92. Sửa mã phòng được; đổi hạng chỉ khi không còn lượt nào gắn với phòng (đổi phòng đã dùng sẽ bán vượt khi đang dọn và lệch lịch sử). Đổi ở `room-setup.service.ts` và trigger `rooms_check_type_change`.
- 93. Khách gọi khách sạn: quản trị toàn hệ thống nhập số điện thoại công khai ở web quản trị (mục Khách sạn), app Khách có nút Gọi ở trang khách sạn và chi tiết đơn; chưa có số thì ẩn nút. Chỉ nhận số Việt Nam (di động, máy bàn, 1800/1900). Cần chạy migration; đưa backend lên trước web quản trị. Đổi ở `hotel-location.schemas.ts`, `hotel_call.dart`; xoá số ở web quản trị là tắt nút.
- 96. App Đối tác cho nhập đơn kênh khi giờ vào đã qua mà giờ ra còn ở phía trước, có cảnh báo trong form, vì khoảng 18% đơn thật nhập sau giờ vào; giờ ra đã qua thì vẫn chặn. Ngày vào lùi được 1 ngày, theo ngày thì bằng số đêm. Đổi ở `channel_booking_dialog.dart` (`_windowError`, `_lateWarning`, `_firstDate`).
- 97. App Đối tác, phiên 12 giờ hết giữa ca: nhắc từ 30 phút cuối, nút "Đăng nhập lại" là đăng xuất rồi vào lại (ẩn khi mất mạng). Phiên tự hết thì màn đăng nhập reo mỗi 3 giây tới khi chạm; chạm rồi mà không đăng nhập thì không reo lại, chỉ còn dòng chữ. Kế toán không nhắc, không reo. Máy không nhận được thông báo đẩy thì màn chính báo kèm cách sửa. Đổi ở `session.dart`, `login_screen.dart`, `home_shell.dart`, `push_service.dart`.
- 99. Báo cáo ngày (app Đối tác, chỉ đọc; Chủ, Quản lý, Kế toán): theo ngày lịch 00:00–24:00 giờ khách sạn, không theo ca. Lượt vào/ra theo giờ nhận/trả phòng; tiền theo lúc ghi khoản, hoàn/sửa bớt tính vào ngày hoàn/sửa; chuyển khoản chưa xác nhận tính trên số thu vào chưa trừ hoàn/sửa bớt; huỷ theo lúc huỷ (chỉ đơn đã xác nhận); không đến theo giờ hẹn (đơn có phòng khách đã đến, hoặc huỷ sau đó, thì không tính); khoản chờ duyệt là số lúc xem. Không cộng tiền mặt với chuyển khoản. Đổi ở `backend/src/report/daily-report.service.ts` và `daily_report_screen.dart`.
- 100. App Đối tác: màn rộng từ 1000 px mở chi tiết đơn ở khung bên phải thay hộp giữa màn; bấm ra ngoài thì đóng. Đổi ở `booking_detail.dart` (`panelFrom`).

- 104. Thông báo đẩy đơn mới: Firebase lỗi tạm thì thử lại 2 lần trong 10 giây (đọc danh sách máy lỗi cũng thử lại 2 lần), vì chưa có SMS dự phòng. Đổi ở `push.notifier.ts` (`retryDelaysMs`, để trống là tắt).
- 105. "Khách đã ở xong" (câu 98: A): kỳ đã qua mà chưa khoá thì hỏi xác nhận như nhập bù (câu 91); được chọn phòng khác hạng; chặn thêm phòng có khách khác thật sự ở trong giờ đó (kể cả khách ra muộn hơn giờ hẹn); đơn còn chờ "Nhận đơn" thì đóng dòng chờ, không tính là Chủ/Quản lý nhận trễ (số đo 60 giây vẫn là chưa ai nhận); không gửi gì cho khách, không đụng tiền; chuyển khoản ghi sau khi chốt vào thẳng đối soát, không qua hàng chờ duyệt (như khách đã nhận phòng). Cần chạy migration `1798040000000`, đưa backend lên trước app Đối tác. Đổi ở `front-desk.service.ts` (`completeMissedStay`).
- 106. Dọn phòng (câu 101, 103: A): bấm "Đã dọn xong" là Chủ, Quản lý, Lễ tân (như nhận, trả phòng); bấm sớm không nhả phút dọn còn lại; "Khách đã ở xong" và dữ liệu trước migration không hiện "Chưa dọn"; chưa dọn vẫn tính là phòng trống khi đã hết phút dọn; trả sớm giữ như cũ (phút dọn đã tính từ lúc trả thật); "Dọn gấp" khi phút dọn sau lúc trả muộn vướng lượt kế tiếp cùng phòng hoặc hạng đã kín, hoặc khách kế tiếp đã tới giờ mà phòng chưa dọn (cả khi dọn 0 phút, vì là tình trạng phòng thật); dọn 0 phút (mặc định) thì trả muộn như trước PR, không bật cờ, máy chủ không báo dọn gấp; gửi lại lệnh trả chỉ báo dọn gấp khi lượt đó còn chưa dọn; lượt `reserved` cũ đã qua giờ mà quầy chưa chốt: không còn làm báo dọn gấp oan; vẫn mất phút dọn (muốn sửa phải đổi lượt cũ hoặc nới chống trùng), ghi ở docs mục 8; báo quầy khác bằng `rooms.changed` (không qua outbox, vì outbox chỉ cho đổi trạng thái booking). Cần chạy migration `1798050000000`, đưa backend lên trước app Đối tác. Đổi ở `front-desk.service.ts` (`checkOut`), `room-cleaning.service.ts`, `staff.policy.ts` (`markRoomsCleaned`).
- 107. Kết ca (câu 102: A): mỗi khách sạn một két đang mở, không gắn với người; mọi khoản tiền mặt ghi mới (thu, hoàn, sửa bớt chọn tiền mặt, kể cả Chủ, Quản lý ghi) và khoản chi vào két đang mở lúc ghi; hai người cùng ca dùng chung két; quên kết ca thì két chạy tiếp, người sau kết gộp; nhân viên bị khoá thì két vẫn mở, người khác kết; tiền đầu ca nhập lúc kết, app không gợi ý; két mở ở khoản tiền mặt hoặc khoản chi đầu tiên sau lần kết trước (chưa ghi gì vẫn kết được, phiếu 0 đồng); khoản chi chỉ huỷ khi két còn mở, ai kết ca được thì huỷ được mọi khoản; phiếu đã kết không sửa; kết ca, khoản chi: Chủ, Quản lý, Lễ tân (Kế toán không); xem lại phiếu: Chủ, Quản lý; tiền ghi trước migration không thuộc két nào. Cần chạy migration `1798060000000`, đưa backend lên trước app Đối tác. Đổi ở `backend/src/cash-shift/`, `staff.policy.ts` (`closeCashShifts`, `viewCashShifts`).
- 108. Sơ đồ giờ: chạm bất kỳ đâu trong ô tên phòng đang "Chưa dọn" là báo đã dọn xong (trước chỉ dòng chữ nhỏ, khó bấm trúng). Vẫn không hỏi lại như trước, nên dễ chạm nhầm hơn. Đổi ở `room_timeline.dart` (`_cleanTap`).

- 109. Tên app Lễ tân trên Android là "OmegaV Lễ tân" (trước trùng tên và biểu tượng với app Khách, máy cài cả hai không phân biệt được). App Khách giữ "OmegaV"; trong app và trên iOS vẫn hiện "Ngơi", tên nào là tên chính thức thì bạn ghi "TL:". Đổi ở `AndroidManifest.xml`.
- 110. Nhật ký thao tác (app Đối tác, chỉ Chủ): hiện mã đơn, mã phòng, tên hạng, mã nhân viên và tên trường tiếng Việt thay cho mã nội bộ; mã không tra được tên thì ẩn, trường chưa dịch thì hiện nguyên. Là tên hiện tại, không phải tên lúc ghi. Đưa backend lên trước app Đối tác. Đổi ở `audit.service.ts` (`LABELS`), `audit_details.dart`.
- 111. Nhận khách tại quầy bị báo hết phòng dù ô phòng còn "Trống": app nói thêm bao nhiêu lượt đang giữ chỗ (tối đa 10 phút) và bao nhiêu lượt đã đặt chưa xếp phòng cùng hạng trùng giờ. Chỉ thêm chữ, không đổi luật bán. Đổi ở `front_desk_store.dart` (`_waitingForRoom`).

## Sẵn sàng
- Bộ tách thư đơn mới G2J, ezCloud đã có (26/12), chưa nối. Chưa làm: tạo đơn và giữ phòng từ email (5.3) khi chưa có chống thư giả (5.2). Chống thư giả cần thư tự động chuyển tiếp hoặc thư gốc (mẫu hiện có là chuyển tiếp tay, mất dấu xác thực). Thư huỷ, đổi giờ: chưa có mẫu, vào "cần xem tay".
- Đề xuất cho đợt ezCloud (chủ dự án chưa trả lời, chốt trước khi tạo đơn): một đơn về cả thư ezCloud và thư kênh thì ezCloud tạo đơn, thư kênh chỉ đối chiếu.
Trống (28/12, 10h): đã đi hết bước 1-5, xem dòng cuối sổ việc.
- Đã xét, không làm: xoá phiên đăng nhập cũ (`staff_sessions`): mỗi ca thêm vài dòng, không làm chậm. App Khách báo hết giờ sớm nếu khách sửa giờ máy đúng lúc đang giữ phòng: rất hiếm, giữ lại được.
- Đã xét, không làm: đọc lại quyền trong transaction ở thao tác đơn, giữ chỗ (nhận, trả, chuyển phòng). Lợi ít (quyền cũ chỉ sót tối đa vài giây, nhật ký vẫn ghi đúng người) mà thêm khoá ở đường quầy dùng nhiều nhất. Làm thì phải khoá nhân viên trước `bookings`.
- Đã xét 26/12, không làm: nhập đơn nhiều phòng lệch giờ có thể đụng khoá với đơn khác cùng lúc (`BookingService.hold`): PostgreSQL huỷ một bên và máy chủ tự chạy lại, chỉ chậm. Khai điều khoản cho kênh `direct`, `walk_in` làm các kỳ cũ cũng bị coi là có đối soát (`settlement-period.ts`): chưa ai khai, hai kênh này không có công nợ. Đăng xuất lúc mất mạng thì máy vẫn nhận "Có đơn mới" tới khi phiên hết hạn (tối đa 12 giờ, không có tên khách): sửa cần gọi mạng nên cũng không chắc gỡ được.
- Đã xét 26/12 chiều, không làm: xoá thư gốc quá hạn chưa chia lô (`intake.service.ts`), chỉ quá 4 giây khi máy chủ tắt rất lâu và dồn rất nhiều thư, có log lỗi. Một thư luôn làm đứt kết nối hộp thư thì các thư sau chờ (`imap-mailbox.reader.ts`): cố ý, để không bỏ sót đơn; quản trị thấy cảnh báo sau 10 phút.
- Đã xét 27/12, không làm: máy chủ bị tắt cứng (mất điện) đúng lúc đang gửi thông báo đẩy thì vài đơn không có thông báo đẩy, app đang mở vẫn nhận đủ (thử: 10 trên 85 đơn khi thông báo đẩy chậm 1,5 giây). Muốn kín thì ghi dấu "đã gửi" theo đơn vào database, đổi lại có thể kêu hai lần. Không chạy hai bản máy chủ chồng nhau: quầy nối bản này không nhận tin từ bản kia, chờ tải lại 20 giây. API quầy nhận đơn ở năm quá xa (app không cho chọn nên chỉ gặp khi gọi thẳng API).
- Đã xét 27/12 sáng, không làm: điện thoại xoay ngang mà bàn phím đang mở thì chỉ còn khoảng 180 px, ô đang gõ trong vài hộp thoại (thu tiền, khoản chi, hồ sơ lưu trú, các hộp ở web quản trị) bị che; xoay dọc thì gõ bình thường. Muốn kín phải đổi các hộp đó thành trang riêng. Nhãn dài ở vài ô bị "…" khi cỡ chữ lớn, ý chính vẫn còn.
- Đã xét 27/12 chiều, không làm: màn tra khách cũ và hộp thư gốc đang mở sẵn vẫn hiện tên tới khi đóng nếu khách sạn bật ẩn danh đúng lúc đó (chỉ Chủ, Quản lý vừa tự mở; tra lại thì máy chủ đã chặn, tự tra lại thì ghi thừa nhật ký). App Khách cũ bỏ qua đơn có trạng thái lạ: hiện máy chủ không có trạng thái nào như vậy; thêm trạng thái mới thì phải sửa app Khách trước (`_stayStatus`).
- Đã xét 28/12, không làm: khách app vừa chuyển phòng thì đơn đó trừ 2 vào số mở bán tới khi phòng cũ dọn xong. Đúng thực tế: lúc đó đơn chiếm hai phòng, trừ 1 thì app bán lấn phòng quầy chừa lại. Lưu hồ sơ lưu trú đúng lúc database đứt có thể ra hai hồ sơ: rất hiếm, Chủ xoá được.
- Đã xét 28/12 sáng, không làm: bổ sung mã đơn kênh đã lưu mà mất phản hồi, bấm lại thì báo "đã có mã": dữ liệu đúng, test hiện có cố ý từ chối cả khi gửi lại đúng mã (`booking.service.ts`, `addExternalCode`).
- Lưu ý trước 31/12 (đã rà sang năm mới, tính tiền và kỳ đối soát đúng): giá lễ khai "31/12–31/12" không kèm khung giờ thì khách nhận phòng sau 0 giờ ngày 01/01 tính giá thường (đúng quy tắc đã chốt). Muốn phủ cả đêm thì khai khung qua nửa đêm, vd. 18:00–06:00, hoặc khai tới 01/01.
- Đã xét 27/12 tối, không làm: thanh đơn trên sơ đồ giờ cao 35 px, ô "Chưa dọn" 43 px (dưới mức 48 px nên có cho ngón tay); tăng thì sơ đồ thấy ít phòng hơn. `npm run db:migrate` lỗi thì in hàng dữ liệu ra màn hình: đã nhắc trong hướng dẫn cập nhật, chưa viết lệnh bọc.
Giao diện (G1–G14) đã xong ngày 24/12, chưa thử máy thật; đã chụp ảnh sau khi đổi, không có ảnh trước.
- PR 419–421 (máy, 28/12): chưa gộp. Cloud đã kiểm đạt lúc 19h30 nhưng auto mode chặn bước gộp: chờ chủ dự án quyết, phiên cloud không tự gộp, không gộp bằng cách khác. Lỗi thấy khi xem bằng mắt (19h50): "Lưới tồn phòng" (PR 420, `inventory_screen.dart`) mở ra ở 0h, điện thoại dọc chỉ thấy 0h–9h nên buổi tối toàn ô "Đã qua"; cần tự cuộn tới giờ hiện tại và giữ cột tên hạng đứng yên khi cuộn ngang. Góp ý cloud, làm sau khi gộp nếu máy chưa sửa: `payments_dialog.dart` `_record()` thêm chặn bấm đúp; `audit_details.dart` thêm nhãn cho `undo`; khoá phòng trả `created:false` thì báo "đã khoá từ trước"; lưới tồn phòng ghi rõ chưa trừ phòng khoá và số mở bán app; trước khi bật cọc, số "Còn lại" phải trừ tiền cọc app Khách. | app Đối tác | Sonnet

## Bị chặn (không làm)
- Phụ thu quá giờ, tiền gia hạn: quầy nhập tay (chủ dự án 24/12), chưa cần app tự tính.
- Đối soát EZCloud: chờ tài liệu câu 1 (8% và 800.000đ là phí gì). Đối soát G2J: thứ tự bước chưa chốt.
- Hoá đơn: chờ tài liệu câu 7; chi phí và VAT đầu vào: câu 6. Email kênh: còn thiếu mẫu huỷ, đổi giờ và thư chưa chuyển tiếp tay (câu 18); KYNP là nguồn gì: câu 5.
- Cắm nhà cung cấp cọc/OTP thật, hoàn cọc thật: chờ câu 6. Trước khi cắm: không ghi `error.message` của nhà cung cấp vào log (`guest-verification.ts`, có thể chứa số điện thoại), tách bước kiểm và tiêu bằng chứng, xét giới hạn 3 đơn một máy trước khi kiểm bằng chứng (đang xét sau, cọc hợp lệ mà bị từ chối thì không ghi cần hoàn), không gọi mạng khi đang khoá, giới hạn lần thử theo máy. Cắm nhà cung cấp tin nhắn thật: số điện thoại trong `providerMessageId` đã được che (PR 375), còn lọt vài số cuối khi giờ viết liền đứng ngay trước số viết tách nhóm (`escalation.worker.ts`). Khi biết dạng mã tin thật thì đối chiếu thêm các dấu ngăn chưa che (`*`, `#`, `;`, `=`, `~`, `·`, ký tự rộng bằng 0, `%20`, hơn 3 dấu liền).
- Trước khi đặt `OBSERVE_APP_KEY`: kiểm NestJS Observe có gửi ra ngoài header `x-device-key`, body hay tham số SQL không, và che đi. Đã thử một phần 27/12 (chuyển đầu nhận về máy mình): không thấy tên, số điện thoại, giấy tờ, mật khẩu, `x-device-key`; có gửi câu lỗi kèm stack và **chuỗi truy vấn trên URL**. Chưa thử hết các đường API.
- Thời hạn giữ hồ sơ lưu trú: chờ hỏi quy định (nút xoá đã có, câu 39).

## Ghi chú môi trường
- Nhánh `ban-giao/20261228-0651-OTA`: chỉ có `docs/scan-giao-dien/.gitignore`, đã đưa vào `main` sáng 28/12. Không làm lại.
- Nhánh `ban-giao/20261223-1700-*`: đã đối chiếu hết ngày 23/12, phần còn thiếu đã vào PR 283. Không làm lại.
- Cloud (23/12): lint, test backend, e2e (Docker hoặc PostgreSQL cài sẵn), lint/test 3 app Flutter, build web `partner_app` và `admin_web` đều chạy được. Build APK chưa được (thiếu Android SDK, `dl.google.com` bị chặn), không có KVM để giả lập: bỏ qua. `customer_app` chưa cấu hình nền web.
- Sau ngày 23/12: cập nhật backend trước app Đối tác (PR 247, app mới gửi trường backend cũ từ chối); chạy `npm run db:migrate` (PR 250).
- Phiên cloud 22/12 lúc 22:00 UTC: xong PR 213-216, dừng vì luật cũ (6 agent phụ mỗi lượt, chờ bạn quyết câu 67-76); luật mới đã bỏ hai lý do này. Khi cập nhật máy thật: đưa backend lên trước app Khách (PR 213).
- Cloud (22/12): chạy được e2e bằng PostgreSQL 16 có sẵn + `apt-get install postgresql-16-postgis-3`; chạy được test Flutter khi clone SDK stable; không có KVM nên thử app bằng bản web dựng tạm (profile, proxy cùng nguồn). Đã thử trọn luồng khách giữ chỗ, xác nhận, quầy thấy đơn mới.
- Thư mục chính D:\Code\OTA đang ở nhánh cũ schema-phong-booking, có sửa chưa commit ở CLAUDE.md và docs/nghiep-vu-khach-san.md (thêm mục "Quy tắc kênh bán" và câu hỏi 9-14). Phiên tự động không đụng. Lưu ý: tài liệu trên main đã đi xa hơn nhánh này (đã có mục 10 và 11 khác), nên khi đưa phần sửa đó lên main phải ghép tay và đánh số lại mục.
- Chỉ phiên quản lý chạy `git fetch`, agent phụ không fetch (tránh lỗi "cannot lock ref").
- Flutter: PUB_CACHE đã đặt cố định sang D:\dev\pub-cache (câu 15). Đã xoá thư mục gói cũ ở ổ C (AppData\Local\Pub\Cache, 147 MB) theo lệnh bạn, 15/12.
- Phiên tự động 17/12: subagent bị chặn chạy `npm.cmd` (ci/test/lint/build) và `docker info` không kết nối; test chỉ tin được qua CI của PR. Worktree nhánh feat/customer-gio-mac-dinh còn sửa dở, chưa commit, chưa có Dart test.
- Worktree mới không có .env nên test database (e2e) không nối được Postgres dev. Cách đã dùng: chạy một Postgres tạm giống CI (image postgis/postgis:16-3.4 có sẵn, cổng 127.0.0.1:55432), xong thì tắt; không đụng container ota-postgres-1.
- node_modules ở thư mục chính thiếu `zod`; worktree mới thì chạy `npm ci`.
- Có 27 worktree cũ trong D:\Code\OTA\.claude\worktrees (ổ D). Phiên tự động không xoá; bạn muốn dọn thì nói.
- Worktree coc-timeout, coc-thu-tu có backend\node_modules là liên kết tới thư mục chính: dọn thì gỡ liên kết trước (rmdir), không xoá đệ quy.

