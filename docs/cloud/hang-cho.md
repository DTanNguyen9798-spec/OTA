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
- TL:

### 68. Thế nào là "kỳ đã đối soát" và ai khoá kỳ? (ghi 22/12 tối)
- Vì sao có: câu 52 bạn muốn sửa đơn thuộc kỳ đã đối soát thì cảnh báo, có khoá kỳ thì chặn. App mới chỉ có bảng đối soát để xem, chưa có nút "đã đối soát" hay "khoá kỳ".
- A: thêm nút "Khoá kỳ" theo tháng và theo kênh cho Chủ, Kế toán; đơn thuộc kỳ khoá thì không sửa được. B: chưa làm khoá kỳ, chỉ ghi lịch sử như hiện giờ.
- Khuyến nghị: A, nhưng cần bạn xác nhận kỳ tính theo tháng hay theo đợt trả tiền của từng kênh. Chưa tự làm.
- TL:

### 69. Kênh mà Chủ chưa chỉnh có được đánh dấu "không hoàn tiền" không? (ghi 22/12 tối)
- Hiện giờ: Chủ đã tắt được từng kênh. Kênh chưa chỉnh (kể cả kênh thêm sau) mặc định ĐƯỢC đánh dấu, như trước khi có công tắc. Lễ tân nay cũng đánh dấu được.
- A: giữ mặc định được đánh dấu. B: mặc định tắt, Chủ bật kênh nào mới đánh dấu được kênh đó (an toàn hơn về tiền, nhưng trước khi Chủ bật thì quầy không đánh dấu được gì).
- Khuyến nghị: A (không làm quầy đổi cách làm đột ngột). Đã tự chọn A. Muốn B thì ghi "TL: B".
- TL:

### 70. Khách sạn tự huỷ đơn kênh đã đánh dấu "không hoàn tiền" thì kênh có còn nợ tiền đơn đó không? (ghi 22/12 đêm)
- Vì sao có: ví dụ đơn G2J 500.000 đã đánh dấu, khách sạn hết phòng nên lễ tân bấm "Huỷ đơn". Đối soát vẫn tính G2J còn nợ khách sạn, vì app không lưu ai là bên huỷ.
- A: giữ như hiện giờ, quầy tự bỏ đánh dấu trước khi huỷ. B: ghi bên huỷ, đơn khách sạn huỷ thì không tính (phải thêm cột và thêm một bước khi huỷ).
- Khuyến nghị: B về lâu dài, nhưng là chuyện tiền nên chưa tự làm. Hiện giữ A; khi huỷ do khách sạn, nhắc lễ tân bỏ đánh dấu.
- TL:

### 71. Đơn Zalo, Facebook chưa thu đồng nào mà đánh dấu "không hoàn tiền" thì có tính doanh thu không? (ghi 22/12 đêm)
- Vì sao có: đơn 500.000 chưa thu, đánh dấu rồi khách huỷ, báo cáo vẫn cộng 500.000 vào giá trị đơn và số xuất hoá đơn, dù đã thu 0.
- A: giữ như hiện giờ. B: kênh nhắn tin trực tiếp chưa thu tiền thì không tính, dù có đánh dấu. Chủ cũng có thể tự tắt đánh dấu cho hai kênh này ngay bây giờ.
- Khuyến nghị: B (không xuất hoá đơn cho tiền chưa thu). Đụng số tiền nên chưa tự làm.
- TL:

### 72. Merge hai bản sửa bảo mật PR #210 và #211 được không? (ghi 22/12 đêm)
- Hiện giờ: (1) Quản lý đặt lại mật khẩu lễ tân đang được Chủ cho duyệt tiền rồi đăng nhập thay để duyệt được; #210 thu quyền đó khi người đặt lại không phải Chủ. (2) Biệt danh gõ số điện thoại bằng chữ số toàn khổ lọt qua chặn; #211 chặn (cần chạy db:migrate). Đã test và review đạt; auto mode chặn bước merge trong phiên tự động.
- A: merge cả hai. B: chưa merge.
- Khuyến nghị: A.
- TL:

### 73. Chủ cấp quyền duyệt tiền khi Quản lý còn biết mật khẩu của nhân viên thì chặn thế nào? (ghi 22/12 đêm)
- Vì sao có: Quản lý biết mật khẩu tạm khi tạo tài khoản hoặc đặt lại; nếu Chủ cấp quyền sau đó, Quản lý vẫn đăng nhập thay được.
- A: trước khi cấp quyền, Chủ tự đặt lại mật khẩu (app nhắc hoặc bắt buộc). B: giữ như hiện giờ, chỉ dựa vào nhật ký.
- Khuyến nghị: A. Chưa tự làm vì đổi cách vận hành.
- TL:

### 74. Mở PR và merge bản chặn số toàn khổ ở nhãn số nhận tin (ghi 23/12 01:00 giờ VN)
- Hiện giờ: code ở nhánh claude/nhan-toan-kho-2212 (chồng trên PR #211), đã đẩy lên; lint, build, test 1100, e2e 658 đạt, review không có lỗi chặn. Auto mode chặn bước tạo PR nên chưa có PR.
- A: bạn mở PR (nền claude/biet-danh-2212) rồi merge sau #211. B: chưa làm.
- Khuyến nghị: A, cùng lúc với câu 72. Sau khi merge chạy npm run db:migrate.
- TL:

### 75. Một điện thoại được giữ cùng lúc bao nhiêu đơn đã xác nhận? (ghi 23/12 03:10 giờ VN)
- Vì sao có: hiện không giới hạn. Một máy có thể đặt, xác nhận rồi đặt tiếp, làm kín phòng cả khách sạn trong vài phút mà không cần cọc; huỷ trước giờ thì không bị tính lượt không đến.
- A: giới hạn số đơn chưa tới giờ của một máy (đề xuất 3, tính trên toàn hệ thống, chỉnh được trong cấu hình). B: giữ như hiện giờ, chờ có cọc/OTP.
- Khuyến nghị: A. Chưa tự làm vì đổi cách khách đặt phòng. A không chặn được người đổi mã máy liên tục.
- TL:

### 76. Người ngoài biết mã nhân viên có thể làm cả quầy không đăng nhập được, sửa không? (ghi 23/12 03:10 giờ VN)
- Vì sao có: sai 5 lần thì khoá 15 phút, tính theo tài khoản. Người biết mã khách sạn và mã nhân viên (ví dụ lễ tân đã nghỉ) cứ gõ sai là khoá được mọi người, kể cả Chủ.
- A: đếm sai theo cả tài khoản lẫn địa chỉ mạng, kèm một mức trần cao hơn cho mỗi tài khoản. B: giữ luật hiện giờ.
- Khuyến nghị: A. Chưa tự làm vì đổi luật khoá đã ghi trong tài liệu.
- TL:

### Việc chỉ bạn làm được (không gấp, làm khi sẵn sàng)
- Chọn nhà cung cấp tin nhắn: mã OTP chống đặt ảo (câu 6) và tin Zalo báo lại sau 60 giây, nền tảng trả tiền (câu 4). Cảnh báo hết hạn mức tin (câu 35) chờ theo.
- Đặt khoá Firebase và thử máy thật: docs/huong-dan-firebase.md. Thử app Khách trên điện thoại thật.
  TL: Không có điện thoại thật, nên chỉ có thể dùng giả lập thôi, m tự chạy xem giải lập nào là tốt nhất rồi tự chạy luôn đi. (22/12, bạn trả lời trong app)
- Trước khi dùng bản mới: chạy các migration chưa chạy (`npm run db:migrate`); đặt máy chủ sau reverse proxy thì khai TRUST_PROXY (backend/.env.example).
  TL: Tự đề xuất rồi làm việc đi. (22/12, bạn trả lời trong app)

## Đã tự chọn (không cần trả lời, muốn đổi thì ghi "TL:" ngay sau dòng)
- 37. Đổi hạng phòng thì giữ giá đã báo, quầy tự thu chênh.
  TREO: Cần xem lại (treo 22/12)
- 38. Chỗ giữ hết hạn thì cho dùng lại cọc cho chỗ giữ mới của cùng máy.
  TREO: Cần xem lại (treo 22/12)
- 29. Khách ở quá giờ: coi phòng còn bận, giữ thêm từng khối 30 phút tới khi quầy bấm trả.
  TREO: Cần xem lại (treo 22/12)
- 11. "Admin" duyệt tiền = Chủ khách sạn, Chủ cấp quyền cho người khác được.
- 12. Khách sạn chỉ thấy đủ thông tin khách khi cả hai nút ẩn danh đều tắt.
- 13. Khu vực chưa phân cấp thành phố/quận, làm khi có thành phố thứ hai.
- 14. Chưa chạy 2 bản backend cùng lúc; khi cần thì dùng PostgreSQL báo tin, không thêm Redis.
  TL: Đồng ý (22/12, bạn trả lời trong app)
- 27. Không cho đổi mã kênh sau khi tạo; cho tắt kênh dù còn đơn. Còn để ngỏ: kênh nhắn tin mới có đối soát giống Zalo/Facebook không.
  TREO: Cần xem lại (treo 22/12)

- 51. Duyệt chuyển khoản: hoàn bằng tiền mặt không đổi số phải nhận; chọn "Không nhận tiền, đã huỷ đơn" không tự huỷ đơn; chỉ người có quyền duyệt xem được hàng chờ.
- 52. Đơn không hoàn tiền: chỉ Chủ, Quản lý đánh dấu hoặc bỏ; không áp cho đơn app Khách và khách vãng lai. Đổi trên đơn cũ làm đổi số đối soát (chưa có khoá kỳ).
  TL: : Đơn không hoàn tiền: Chủ, Quản lý và lễ tân được đánh dấu hoặc bỏ đánh dấu, mọi thay đổi ghi lịch sử; áp dụng theo danh sách nền tảng Chủ bật ở trang quản trị. sửa đơn thuộc kỳ đã đối soát thì cảnh báo và ghi lịch sử, chặn khi đã có khoá kỳ. (22/12, bạn trả lời trong app)
- 53. Số đo nhận đơn trong 60 giây: chỉ Chủ, Quản lý xem.
  TL: Số đo nhận đơn trong 60 giây chỉ Chủ và Quản lý xem, có tùy chỉnh, có tooltip giải thích khi đưa chuột vào tiêu đề tham số; đơn huỷ không tính; vẫn lưu bản ghi đơn nhận trễ theo lễ tân (chỉ mã đơn, mã lễ tân, thời gian) để đánh giá KPI hằng tháng. (22/12, bạn trả lời trong app)
- 54. Đơn nhiều phòng: hạng thiếu phòng thì app khoá nút Lưu chứ không tự bớt.
  TREO: Cần xem lại (treo 22/12)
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

## Sẵn sàng
- Cảnh báo kỳ đối soát đã qua khi sửa giá, thu tiền, sửa giờ (đánh dấu không hoàn tiền đã có ở #197); sau đó khoá kỳ theo khuyến nghị câu 68, tạm chọn kỳ theo tháng và theo kênh. | backend/src, apps/partner_app | opus
- Làm theo khuyến nghị các câu 70, 71, 73, 75, 76, mỗi câu một PR. | backend/src | opus
- PR #210, #211 (câu 72) rồi nhánh claude/nhan-toan-kho-2212 (câu 74): cập nhật main, chạy lại kiểm tra, đủ điều kiện thì merge. | backend/src | opus
- Ô nhập toạ độ khách sạn để app Khách hiện khoảng cách (kiểm #202 trước). | admin_web, backend/src | sonnet
- Màn xem KPI đơn nhận trễ theo lễ tân hằng tháng: TL 53 chỉ yêu cầu lưu (đã có trong booking_acks); muốn có màn xem thì làm lát riêng. | backend/src/alert | opus
- App Khách: `defaultWindowFor` còn ném lỗi khi hôm nay hết giờ vào và hạn đặt trước là 1 ngày (hiện khó gặp vì màn chính dùng quy tắc chung 3 ngày). Cần chốt app hiện gì. | apps/customer_app/lib/domain/stay_window.dart | -
- Đổi khoá Firebase nhầm project thì FCM trả SENDER_ID_MISMATCH và app xoá sạch token máy quầy. Sửa: chỉ xoá khi UNREGISTERED. Đang đúng theo docs/thiet-ke-nhan-don.md nên chưa đổi; làm khi đặt khoá Firebase. | backend/src/push/fcm.client.ts | sonnet


## Bị chặn (không làm)
- Hạng không còn phòng hoạt động mà còn lượt Full Day thì vẫn báo (PR #172): chờ chủ dự án chốt có muốn ẩn không.
- Ghi giá vào đơn phần còn lại: chưa chốt phụ thu quá giờ, tiền gia hạn, giá cuối tuần/lễ.
- Đối soát EZCloud: chờ tài liệu câu 1 (8% và 800.000đ là phí gì). Đối soát G2J: thứ tự bước chưa chốt.
- Hoá đơn: chờ tài liệu câu 7; chi phí và VAT đầu vào: câu 6. Booking từ kênh qua email: câu 9; KYNP là nguồn gì: câu 5.
- Cắm nhà cung cấp cọc/OTP thật, hoàn cọc thật: chờ câu 6. Trước khi cắm: tách bước kiểm và tiêu bằng chứng, không gọi mạng khi đang khoá, giới hạn lần thử theo máy.
- Thời hạn giữ hồ sơ lưu trú: chờ hỏi quy định (nút xoá đã có, câu 39).

## Ghi chú môi trường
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

