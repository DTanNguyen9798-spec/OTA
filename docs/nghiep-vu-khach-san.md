# Nghiệp vụ khách sạn (rút từ workbook vận hành đang dùng)

Nguồn: Google Sheet vận hành của chủ dự án, đọc ngày 12/12/2026. Tài liệu này **không chứa dữ liệu khách**.
Ký hiệu: **[Có]** = thấy trong dữ liệu/công thức. **[Suy ra]** = suy luận, cần xác nhận. **[Đề xuất]** = thiết kế cho app mới, chưa duyệt.

## 1. Phòng và loại lưu trú [Có]

18 phòng, 6 tầng × 3 phòng. Sức chứa theo hạng khớp với công thức đếm phòng trống:

| Hạng | Số phòng | Phòng |
|---|---|---|
| STANDARD | 6 | 102, 202, 302, 402, 502, 602 |
| DELUXE | 7 | 101, 103, 201, 203, 301, 303, 401 |
| LUXURY | 5 | 403, 501, 503, 601, 603 |

| Loại | Vào mặc định | Ra mặc định |
|---|---|---|
| Hour | Giờ nhập | Giờ nhập; nếu trống, tạm giữ 6 giờ |
| Night | 22:00 | 12:00 hôm sau |
| Day | 14:00 | 12:00 hôm sau (có thể nhiều ngày) |

- Giờ ra nhỏ hơn hoặc bằng giờ vào thì hiểu là hôm sau.
- **Đã chốt 14/12/2026:** khách đặt "Qua đêm" trên app được tới 03:00 sáng của đêm đó. Đặt sau 22:00 thì giờ vào là bước 30 phút kế tiếp, vẫn trả phòng lúc 12:00.
- **Đã chốt 14/12/2026:** ba quy tắc nhận khách do từng khách sạn cài. Mặc định: theo ngày vào trễ tới 03:00 sáng (trả phòng 12:00), theo giờ tối đa 8 giờ, đặt trước 3 ngày. Backend lưu ở `hotels` (`guest_day_last_start_hour`, `guest_max_hours`, `guest_bookable_days`), xem và sửa bằng `/hotel/booking-rules` (mục 11).
- Phòng trống = sức chứa của hạng − **số phòng bận cao nhất tại một thời điểm** trong khung giờ. Cancelled và No-show không tính.
- Booking nhiều phòng đang nằm trong ghi chú ("2 phòng standard + 1 phòng deluxe") hoặc ô phòng ("202,302"), rồi được dò bằng regex.
- Có cảnh báo "Full Day": booking loại Day đã lấp hết hạng trong khi ngày đó vẫn có khách Hour/Night.

## 2. Vòng đời booking

Trạng thái hiện có: `Checked in`, `Cancelled`, `No-show`, hoặc trống (chưa chốt).

Nguồn: Zalo, G2J, EZ Agoda, EZ Booking, EZ Trip, EZ Tiket, Facebook, Other, KYNP. Nhóm `EZ` đi qua EZCloud.

1. Lễ tân tạo/sửa booking ở **khung nhập duy nhất**. Gõ CCCD/hộ chiếu, điện thoại hoặc nick để tra khách cũ.
   - **Đã làm 17/12/2026 (tra khách cũ):** `POST /guest-lookup` body `{ query }` (không để trên URL), app Lễ tân nút "Tra khách cũ". So khớp **đúng** số giấy tờ, điện thoại (bỏ dấu cách/chấm, `+84` = `0084` = `0`) trong hồ sơ lưu trú, hoặc biệt danh (bỏ hoa thường); không tìm theo họ tên, không tìm một phần. Chỉ khách sạn mình, chỉ đơn đã nhận phòng, tối đa 5 đơn (`truncated` khi còn), 30 lần/phút. Trả mã đơn, biệt danh, phòng, lần ở gần nhất, id hồ sơ (xem đủ qua `GET /stay-guests/:id`, có nhật ký); họ tên theo hai nút ẩn danh, không trả điện thoại/giấy tờ. Mỗi lần tra ghi `guest_lookup.searched` (không có chuỗi đã gõ). **Quyền (chốt 22/12/2026):** như "xem giấy tờ khách cũ" (chủ, quản lý; lễ tân chưa được).
2. Khách đến: chốt `Checked in`, ghi giờ nhận phòng thực tế và mã lượt check-in.
3. Booking quá hạn chưa chốt vào danh sách "BOOKING CHƯA CHỐT", tự kiểm tra lúc 06h, 12h, 18h, 24h.
4. Tiền chuyển khoản: khách **đã check-in** rồi mới thanh toán thì tiền đi thẳng vào đối soát, không chờ duyệt; các trường hợp khác vào hàng chờ duyệt (xem "Duyệt chuyển khoản", mục 3; chốt 15/12/2026). Có người lưu trú thì vào hàng chờ khai lưu trú. Đủ điều kiện thì vào hàng chờ xuất hoá đơn.

### Luồng booking từ kênh về (chủ khách sạn mô tả, 14/12/2026)
Hiện lễ tân nhập tay booking từ mọi kênh vì chưa kéo tự động được, nên hay sai và sót. Luồng mong muốn:
1. Booking từ kênh tự về, hiện thành **bảng kê booking mới**.
2. Người có quyền **duyệt tay** là **admin** (chốt 15/12/2026), có nút duyệt nhanh tất cả. Nên có phân quyền cho việc này (mục 11).
3. Booking đã duyệt chuyển sang **chờ khách nhận phòng**.
4. Bấm **check-in** thì booking mới tính là thành công; lúc đó tiền mới vào đối soát (trừ khoản chờ duyệt theo mục 3), người ở vào khai lưu trú, khoản thu vào xuất hoá đơn.

Các kênh báo booking qua **email và app đối tác**; chưa biết kênh nào dùng cách nào (mục 10, câu 9). Bốn kênh `EZ` đều đi qua EZCloud. Chốt 15/12/2026: hiện **EZCloud và G2J là hai kênh chính**, nên hiện chỉ có hai đầu mối cần nối: EZCloud và G2J; Zalo, Facebook, KYNP và kênh khác có nhưng ít khách. Thiết kế phải cho **bổ sung kênh đầu mối mới** về sau.
**Đã làm (quản trị kênh):** quản trị hệ thống thêm, đổi tên, bật/tắt kênh trên web quản trị (`/platform/channels`, `PlatformPolicy.manageChannels`, ghi `platform_audit_log` `channel.created`/`channel.updated`). Không xoá kênh. **Mã kênh không đổi được** và "kênh cấp mã đơn" (`has_external_code`) chỉ chọn lúc tạo (database chặn; tự chọn bên an toàn, chưa hỏi chủ dự án). **Kênh nhắn tin** (`channels.is_messaging`, migration `1797930000000`; chủ dự án chốt 24/12/2026 kênh nhắn tin thêm sau đối soát giống Zalo, Facebook): ô "Kênh nhắn tin" chọn lúc tạo kênh trên web quản trị, cũng **chỉ chọn lúc tạo** (database chặn; câu 86: đổi sau sẽ làm đổi số đối soát của đơn cũ). Zalo, Facebook có sẵn cờ, kênh có trước giữ nguyên (không phải kênh nhắn tin). View `booking_settlement`, báo cáo kênh và khoá kỳ đọc cờ này thay cho danh sách `zalo`, `facebook` viết cứng; `GET /channels` trả thêm `isMessaging`, `GET /bookings` trả thêm `channelIsMessaging` (app Đối tác thiếu trường thì theo mã Zalo, Facebook như trước). Tắt kênh chỉ chặn **booking mới** (trigger `bookings_channel_active`); booking đã có vẫn xác nhận, nhận phòng, huỷ, đối soát bình thường, nên tắt được cả khi kênh còn đơn đang chạy. Kênh `direct` (app Khách) và `walk_in` (tại quầy) luôn bật. Tên kênh không trùng (không phân biệt hoa thường). Kênh mới không phải kênh nhắn tin đối soát theo nhánh mặc định của view (`needs_review` khi chưa thu tiền), điều khoản kênh (`channel_terms`) nhập qua API `/platform/hotels/:hotelCode/channel-terms` (có màn trên web quản trị, `admin_web/lib/ui/channel_terms_screen.dart`; xem dòng `channel_terms` ở phần "Đã làm 15/12/2026" bên dưới). **Quầy lễ tân** đọc kênh đang bật qua `GET /channels` (quyền `operateBookings`; chỉ mã, tên, có mã đơn): xác nhận đơn giữ chỗ chỉ hỏi mã đơn khi kênh có cấp mã. Không tải được danh sách kênh, hoặc đơn cũ thuộc kênh đã tắt, thì app vẫn hiện ô mã (không bắt buộc) và để máy chủ kiểm; nhận khách vãng lai không phụ thuộc danh sách này. Tên kênh trên đơn lấy từ `GET /bookings`, nên đơn của kênh đã tắt vẫn đúng tên.
**Đã làm (nhập đơn kênh tại quầy, 16/12/2026):** app Lễ tân có nút "Nhập đơn kênh" (ẩn với kế toán; máy chủ chặn bằng `operateBookings`). Lễ tân chọn kênh từ `GET /channels`, loại khách, giờ vào, số giờ hoặc số đêm, hạng phòng (số còn trống lấy từ `GET /bookings/availability`), biệt danh, và mã đơn nếu kênh có cấp mã. App gọi `POST /bookings` (giữ chỗ) rồi `POST /bookings/:id/confirm`; không thêm cột mới. Khi bỏ giữ chỗ, app gọi `POST /bookings/:id/release-hold` (chỉ huỷ đơn đang giữ chỗ, ghi nhật ký `booking.cancelled`). **Một đơn nhiều phòng (17/12/2026):** mỗi hạng có nút bớt/thêm phòng (tối đa số còn trống và 20 phòng một đơn như `holdSchema`), các phòng chung loại khách và khung giờ, gửi một `POST /bookings` với mảng `rooms`; máy chủ giữ đủ hoặc không giữ phòng nào. Đổi khung giờ làm hạng thiếu phòng thì app **không tự bớt**, báo và khoá "Lưu đơn" tới khi lễ tân sửa (tự chọn, chưa hỏi chủ dự án). Chưa có: mỗi phòng một khung giờ hoặc loại khách khác nhau.
- Lựa chọn **tự chọn, chưa hỏi chủ dự án:** ẩn `walk_in` (đã có luồng khách vãng lai) và `direct` (kênh của app Khách: nút ẩn danh app Khách và mã check-in gắn theo kênh này). Giờ ra mặc định như khách vãng lai: qua đêm, theo ngày trả 12:00. Mã đơn của kênh không bắt buộc (như lúc xác nhận).
- Chống tạo trùng: nút khoá khi đang gửi. Đã giữ chỗ thì bấm lại chỉ xác nhận lại đúng đơn đó (xác nhận gửi lại vẫn là một đơn). Mất mạng lúc giữ chỗ: app **không tự nhận** đơn nào (quầy khác có thể vừa nhập đơn giống hệt), chỉ báo lễ tân xem danh sách; giữ chỗ thừa (nếu có) tự hết hạn sau 10 phút. Mất mạng lúc xác nhận mà danh sách thấy đơn đã xác nhận thì coi như xong. Kênh có mã thì database chặn trùng mã.
- "Bỏ đơn" khi đang giữ chỗ gọi `POST /bookings/:id/release-hold` (quyền `operateBookings`): máy chủ khoá đơn và **chỉ huỷ khi còn `held`** (ghi `booking.cancelled`, `fromStatus: held`); đơn đã xác nhận, đã huỷ, hết hạn thì không đổi gì, trả trạng thái đang có. Đơn đã xác nhận thì app báo "không bỏ, muốn huỷ thì huỷ trong danh sách"; lỗi thì báo giữ chỗ tự hết hạn.
- Giờ vào đã qua mà giờ ra còn ở phía trước thì cảnh báo và vẫn lưu được (nhập muộn, 24/12/2026); ngày vào lùi được một ngày, theo ngày thì lùi được bằng số đêm. Giờ ra đã qua thì không gửi (kiểm cả lúc bấm), vì máy chủ không cho nhận phòng khi đã hết giờ. Số phòng trống tính từ giờ vào đã chọn. Qua đêm, theo ngày mà giờ ra cách giờ vào dưới 6 giờ thì hiện cảnh báo (không chặn, không đổi cách tính); theo ngày mặc định vào 14:00. Ngày chọn được giới hạn để giờ ra nằm trong khoảng danh sách đơn app tải (360 ngày).
[Đề xuất] Làm kênh email trước: khách sạn chuyển tiếp email xác nhận về hộp thư của hệ thống, hệ thống tách thành booking chờ duyệt. Kênh chỉ có app thì lễ tân vẫn nhập tay cho đến khi có cách khác.

**Trạng thái đang bị dùng chồng nghĩa [Có]:** booking G2J khách huỷ nhưng không được hoàn tiền vẫn ghi `Checked in` kèm cờ riêng, vì khách sạn vẫn có doanh thu.
**[Đề xuất]** Tách ba trục độc lập:
- Lưu trú: `pending → confirmed → checked_in → checked_out`, hoặc `cancelled`, `no_show`.
- Thanh toán: chưa thu, thu một phần, đã thu, lệch, đã hoàn, **giữ tiền huỷ**.
- Nguồn tiền: khách sạn thu hay kênh thu hộ.

## 3. Tiền

Sheet ghi theo **nghìn đồng**; hoá đơn và nhật ký ghi theo đồng. [Đề xuất] App lưu số nguyên VND ở mọi nơi.

| Cột | Nghĩa |
|---|---|
| BANKING | Chuyển khoản, khách sạn thu |
| CASH | Tiền mặt, khách sạn thu |
| DEBT | Công nợ: kênh thu hộ, trả lại sau |

Một booking có thể có nhiều hình thức cùng lúc.

### Duyệt chuyển khoản [Có]
- Áp dụng cho booking có tiền chuyển khoản, theo dõi từ 16/11/2026.
- Chốt 15/12/2026: khách **đã check-in** rồi thanh toán thì tiền đi thẳng vào đối soát, không cần chờ duyệt. Các trường hợp khác vào hàng chờ duyệt. Chỉ **Chủ** duyệt (mục 11), hoặc người Chủ cấp quyền `approve_payments` ở màn nhân viên (đã làm khung quyền 16/12/2026). API: `GET /payment-reviews` (hàng chờ), `POST /payment-reviews` (duyệt hàng loạt); bảng `payment_reviews` và nhật ký chỉ thêm `payment_review_log` (`backend/src/payment/payment-review.service.ts`). Sửa bớt bằng chuyển khoản mới đổi số phải nhận; hoàn bằng tiền mặt không đưa khoản đã duyệt về chờ duyệt lại. `status=reviewed` xếp mới duyệt trước; quá 500 khoản thì có header `X-Truncated: true`. Mỗi khoản gửi kèm `expectedReviewedAt`, `expectedVnd` (tuỳ chọn): khoản đã bị người khác duyệt thì `409 review_changed`, không ghi cả lượt.
- Người duyệt nhập **thực nhận**. Kết quả: `Đã khớp`, `Lệch tiền`, `Chưa thấy tiền`, `Không nhận tiền – Đã hủy booking`.
- Hoàn/sửa bớt chọn chuyển khoản trên khoản đã duyệt thì về `Chờ duyệt lại`; chọn tiền mặt, hoặc sửa giá, thì không.
- Nhật ký chỉ thêm, có mã yêu cầu để bấm hai lần không ghi trùng. Duyệt hàng loạt được.

### Đối soát G2J [Có]
- Hai kỳ mỗi tháng: ngày 01–15 và 16–cuối tháng, **theo ngày check-out**.
- Sheet: hoa hồng = 16,2% × (DEBT + BANKING + CASH), **làm tròn từng booking rồi mới cộng**. App tính trên **giá trị đơn** (mục 12), không gồm tiền ở thêm thu tại quầy.
- Phí dịch vụ (thường 3.000đ/booking) chỉ tính khi khách trả tiền tại khách sạn.
- Công nợ ròng = DEBT − hoa hồng − phí dịch vụ.
- **Đã làm (báo cáo chỉ đọc, 17/12/2026):** `GET /settlements/g2j?month=YYYY-MM&half=1|2` (`backend/src/settlement/`), quyền `viewSettlements` (Chủ, Quản lý, Kế toán; chủ dự án chốt 22/12/2026). Số từng đơn lấy nguyên từ view `booking_settlement`; DEBT = gốc hoa hồng − tiền đơn khách sạn thu. Chỉ cộng đơn `counted` có đủ điều khoản; đơn cần xem, chưa trả phòng, huỷ đúng hạn liệt kê riêng. Báo riêng (không đổi tổng): tiền thu thêm (câu 13), đơn còn chuyển khoản chưa duyệt hoặc duyệt lệch (bỏ qua khoản đã hoàn hết bằng chuyển khoản mà thực nhận chưa có hoặc bằng 0; báo cáo theo kênh cũng vậy). Không trả tên khách. App Đối tác: bấm một dòng thì mở chi tiết đơn (kể cả đơn cũ) để sửa giá, khoản thu, giờ, bên huỷ; Kế toán chỉ xem được giá và khoản thu. Chưa có: VAT 8%.
- **Sửa đơn thuộc kỳ đã qua** (chốt 22/12/2026, câu 52): đánh dấu không hoàn tiền, ghi giá, thu tiền, hoàn/sửa khoản thu, sửa giờ lượt đã chốt, "Khách đã ở xong" (mục 8, câu 98) đều trả `409` `settlement_period_ended` kèm kỳ; gửi lại với `confirmEndedPeriod: true` thì ghi, nhật ký thêm `endedPeriodFrom`, `endedPeriodTo` (sửa giờ kéo đơn sang kỳ đã qua khác thì thêm `movedToPeriodFrom`, `movedToPeriodTo`). Không hỏi khi: không đổi gì, gửi lại đúng mã yêu cầu đã ghi, đơn chưa kết thúc (`open`), đơn `walk_in`/`direct` chưa khai điều khoản. Huỷ đơn chỉ cảnh báo khi có gửi bên huỷ (câu 70), vd. huỷ đơn đã chốt không đến; kỳ đã khoá thì luôn chặn. Nhập đơn lùi giờ (`POST /bookings`, nhập bù) cũng vậy: giờ ra muộn nhất rơi vào kỳ đã qua thì `409` `settlement_period_ended`, gửi lại kèm `confirmEndedPeriod: true` thì giữ chỗ, nhật ký `booking.held` có kỳ; kỳ đã khoá thì `409` `settlement_period_locked`. App Đối tác chặn giờ ra đã qua (giờ vào đã qua thì cho nhập, câu 96) nên chưa gặp hộp hỏi này.
- **Khoá kỳ** (làm 23/12/2026 theo khuyến nghị câu 68, chủ dự án chưa trả lời): bảng `settlement_locks`, một dòng cho một kỳ của một kênh. Kỳ theo điều khoản của kênh (nửa tháng hoặc cả tháng) có hiệu lực ngày 1, chưa khai thì coi là nửa tháng; đổi kiểu kỳ giữa tháng thì áp từ tháng sau.
  - API: `GET /settlements/locks?month=YYYY-MM` (`viewSettlements`); `POST /settlements/locks` `{ channelCode, from }` (`lockSettlements`: Chủ, Kế toán); `POST /settlements/locks/unlock` `{ channelCode, from, reason }` (`unlockSettlements`: chỉ Chủ, bắt buộc lý do). Ghi `settlement.locked`, `settlement.unlocked`. App Đối tác: nút "Khoá kỳ" ở màn Đối soát.
  - Chỉ khoá kỳ đã hết và không còn đơn chưa kết thúc. Đơn "cần xem" và đơn thiếu điều khoản kênh (`missingTerms`, thiếu hoa hồng hoặc phí nên chưa có công nợ; kênh nhắn tin như Zalo, Facebook chưa khai điều khoản thì không tính là thiếu) không chặn khoá, app nhắc trước khi khoá. `counted` đếm giống báo cáo G2J và báo cáo kênh. Ngoại lệ: Zalo, Facebook có điều khoản đầu tiên bắt đầu giữa kỳ thì khoá kỳ xét theo ngày ra của từng đơn, còn báo cáo kênh xét theo ngày cuối khoảng, nên số đếm có thể lệch (không lệch tiền). Nhật ký khoá ghi thêm tổng hoa hồng và công nợ ròng lúc khoá, để còn mốc so khi quy tắc tính đổi.
  - Kỳ đã khoá: mọi thay đổi làm đổi số đối soát của đơn trong kỳ, hoặc đưa đơn vào kỳ, trả `409` `settlement_period_locked`, kể cả khi đã xác nhận. Trigger trong database chặn mọi đường ghi vào đơn, lượt ở và khoản thu; sửa thẳng bảng `channel_terms` trong database thì không bị chặn (API chỉ nhận điều khoản từ ngày mai). Duyệt chuyển khoản vẫn làm được vì không đổi số đối soát.

### Đối soát EZCloud [Có]
- Công nợ ròng = DEBT − 8% × tổng tiền − 800.000đ. Ý nghĩa của 8% và 800.000đ **cần xác nhận**.
- Tổng theo kênh lọc theo ngày ghi nhận, nhưng công nợ ròng lọc theo ngày check-out. Hai số có thể lệch ở booking vắt qua tháng.

### Báo cáo theo kênh
- **Đã làm (chỉ đọc, 22/12/2026):** `GET /settlements/channels?from=YYYY-MM-DD&to=YYYY-MM-DD` (`backend/src/settlement/channel-report*.ts`), quyền `viewSettlements`. Mỗi kênh một dòng: phần **ghi nhận** (số đơn, giá trị, khách sạn thu, thu thêm) lọc theo `confirmed_at`, phần **công nợ** (hoa hồng, phí, ròng) lọc theo ngày check-out, cùng cách tính với đối soát G2J. Không trả tên khách. App Đối tác: nút "Theo kênh" ở màn Đối soát G2J, xem theo tháng. Kênh nhắn tin (Zalo, Facebook, cờ `is_messaging`) chỉ ghi "không có công nợ" khi chưa khai điều khoản.
- Kênh chưa có điều khoản (EZCloud, câu 1 và 15) hiện công nợ "Chưa biết", không điền 0.
- **Tự chọn, chưa hỏi chủ dự án:** "ngày ghi nhận" = ngày đơn được xác nhận; `walk_in`, `direct`, `zalo`, `facebook` coi là khách trả thẳng, không hiện công nợ (trừ khi có khai điều khoản).

### Báo cáo ngày
- **Đã làm (chỉ đọc, 24/12/2026):** `GET /reports/daily?date=YYYY-MM-DD` (`backend/src/report/`), quyền `viewSettlements` (Chủ, Quản lý, Kế toán; lễ tân 403). Ngày lịch 00:00–24:00 theo múi giờ khách sạn, không nhận ngày tương lai. Không trả tên, số điện thoại khách, mã đơn. App Đối tác: mục "Báo cáo ngày" trong nhóm Tiền.
- Mỗi số một mốc ngày:
  - **Lượt vào, lượt ra** (đơn vị phòng): giờ nhận phòng, giờ trả phòng (lượt chốt bằng "Khách đã ở xong" thì là giờ vào, giờ ra hẹn, mục 8). Chuyển phòng không thêm lượt: lượt vào bỏ lượt có `moved_from_id`, lượt ra bỏ lượt cũ đã chuyển đi.
  - **Tiền khách sạn ghi nhận**: lúc ghi khoản tiền (`payments.created_at`), gồm cả thu thêm tại quầy, không gồm tiền kênh thu hộ. Tiền mặt và chuyển khoản tách riêng, không cộng chung. "Hoàn/sửa bớt" nằm ở ngày ghi hoàn/sửa và theo hình thức của lần hoàn/sửa; database không phân biệt hoàn với sửa.
  - **Chuyển khoản chưa xác nhận**: phần của số thu vào **chưa trừ** hoàn/sửa bớt, gồm khoản đang chờ duyệt, chờ duyệt lại hoặc duyệt không khớp, kể cả khi đã hoàn/sửa hết (`REVIEW_NOT_MATCHED`). Khác báo cáo theo kênh và G2J: hai báo cáo đó bỏ khoản đã hoàn hết mà chưa nhận tiền. Chuyển khoản sau khi nhận phòng (`reconciled_direct`) không qua duyệt nên không nằm trong đó. Xét trạng thái duyệt lúc xem nên số của ngày cũ có thể đổi.
  - **Huỷ** (đơn vị đơn): theo `cancelled_at`, chỉ đơn đã xác nhận; giữ chỗ bị bỏ không tính.
  - **Không đến** (đơn vị đơn): theo giờ hẹn vào. Đơn nhiều phòng tính một lần; đơn có phòng khách đã đến, hoặc đã huỷ sau đó, thì không tính.
  - **Khoản chờ duyệt**: đếm lúc xem, mọi ngày, gồm chờ duyệt lại.
- Đây không phải số đối soát, cũng không phải kết ca hay quỹ (kết ca: mục dưới). Chưa có: giờ phòng có khách, công suất, đơn theo kênh trong ngày.

### Kết ca [Có]
- **Đã làm (câu 102: A, chủ dự án chốt 25/12/2026):** mỗi ca một két riêng; có chi lặt vặt lấy từ két. `backend/src/cash-shift/`, migration `1798060000000_ket-ca`. App Đối tác: mục "Kết ca" trong nhóm Tiền (Chủ, Quản lý, Lễ tân), "Phiếu kết ca" (Chủ, Quản lý).
- **Két:** mỗi khách sạn có đúng một két đang mở. Mọi khoản tiền mặt ghi mới (thu, thu thêm, hoàn và sửa bớt chọn tiền mặt, bất kể ai ghi, kể cả Chủ, Quản lý) và mọi khoản chi thuộc két đang mở lúc ghi; chuyển khoản không tính. Chưa có két mở thì tự mở két mới ở khoản đầu tiên. Kết ca đóng két; khoản ghi sau đó vào két mới. Database gán két (trigger trên `payments` và `cash_expenses`, khoá dòng két), code không tự gán. Hoàn tiền mặt cho khoản thu của ca trước tính vào ca đang mở (tiền ra khỏi két lúc đó).
- **Tiền phải có** = tiền đầu ca + tiền mặt thu vào − hoàn/sửa bớt bằng tiền mặt − khoản chi chưa huỷ. **Thừa/thiếu** = tiền đếm được − tiền phải có (dương thừa, âm thiếu). Tiền đầu ca và tiền đếm được do người kết ca nhập lúc kết; app không gợi ý tiền đầu ca. Số cộng do database tính lúc đóng két.
- **Ghi chú thừa/thiếu** (không bắt buộc): người kết ca nhập lúc kết, 1–200 ký tự, một dòng; app nhắc không ghi tên, số điện thoại khách. Bất biến như phiếu, chỉ nằm ở cột `cash_shifts.close_note` (migration `1798070000000_ghi-chu-ket-ca`), không ghi vào nhật ký thao tác hay log máy chủ. App cũ không gửi vẫn kết được.
- **Từng khoản tiền mặt của phiếu** (chỉ đọc; Chủ, Quản lý): giờ ghi, mã đơn, loại (tiền phòng, thu thêm), số tiền (âm là hoàn/sửa bớt), cũ nhất trước, 50 khoản một trang. Không có tên hay số điện thoại khách. Cộng lại đúng số thu vào và hoàn/sửa bớt của phiếu.
- **Khoản chi:** số tiền (số nguyên VND, 1 tới 1 tỷ) và lý do (1–200 ký tự, không xuống dòng), ghi bất kỳ lúc nào trong ca. Không sửa, không xoá; ghi nhầm thì **huỷ** khi két còn mở (dòng vẫn hiện, ghi người huỷ và lúc huỷ, không tính vào chi). Ai kết ca được thì ghi và huỷ được mọi khoản chi của két. Lý do chỉ nằm ở bảng `cash_expenses`, không ghi vào nhật ký thao tác hay log máy chủ.
- **Phiếu đã kết** không sửa, không xoá (trigger chặn cả sửa thẳng database); khoản chi của két đã kết không huỷ được (`409 cash_shift_closed`). Chưa có cách sửa phiếu kết nhầm (chủ dự án chưa nói cần).
- **Ghi đúng lúc kết ca:** kết ca giữ khoá dòng két, chờ các lệnh ghi tiền đang dở xong rồi mới cộng; lệnh ghi tới sau chờ kết xong rồi vào két mới. App gửi kèm số đang thấy (`expected`: két, thu vào, hoàn/sửa bớt, khoản chi); khác số lúc chốt thì `409 cash_shift_changed`, không chốt, app tải lại. Hai người cùng kết một két: một phiếu, người sau 409.
- **Gửi lại:** khoản chi và kết ca có `requestId` do app sinh; gửi lại cùng mã trả đúng khoản/phiếu cũ, mã dùng lại cho số khác (kể cả ghi chú khác) `409 request_id_reused`. App mất mạng lúc gửi thì có nút "Gửi lại" dùng đúng mã cũ.
- **Tiền ghi trước migration** không thuộc két nào (cột `payments.cash_shift_id` để trống), không dồn vào ca đầu.
- API: `GET /cash-shifts/current` (két đang mở, số lúc xem, khoản chi), `POST /cash-shifts/current/expenses` `{ requestId, amountVnd, reason }`, `POST /cash-shifts/expenses/:id/void`, `POST /cash-shifts/current/close` `{ requestId, openingCashVnd, countedCashVnd, expected, note? }` (quyền `closeCashShifts`); `GET /cash-shifts?limit=&before=` (mới nhất trước, `before` là `seq` dòng cuối), `GET /cash-shifts/:id` (phiếu kèm khoản chi, `note`; két đang mở `404`), `GET /cash-shifts/:id/payments?limit=&after=` (từng khoản tiền mặt, `after` là `id` dòng cuối, tối đa 100 một trang) (quyền `viewCashShifts`). Đọc lại quyền trong transaction. Nhật ký: `cash_shift.expense_recorded`, `cash_shift.expense_voided` (mã khoản, số tiền, không có lý do), `cash_shift.closed` (đủ số của phiếu, không có ghi chú).
- Không đổi số đối soát, báo cáo ngày, báo cáo kênh. Chưa có: danh sách từng khoản tiền mặt của két đang mở, nhiều két cùng lúc trong một khách sạn (vd. hai quầy).

[Đề xuất] Tỷ lệ, phí, kỳ và mốc ngày là **cấu hình theo kênh, có ngày hiệu lực**. Không viết cứng trong code.

## 4. Hoá đơn [Có]
- Trước thuế = tiền phòng / 1,08.
- Cột `TAX` trong DATA thực chất là **giá trị đưa lên hoá đơn**, không phải tiền thuế. Đầu 07/2026 có dòng ghi trước thuế, về sau ghi sau thuế. Cần chuẩn hoá khi nhập dữ liệu cũ.
- Hoá đơn sinh theo sự kiện: `ARRIVAL` (khách đến) hoặc `PAYMENT` (nhận tiền). Trạng thái: `pending`, `issued`, `needs_review`.
- Chụp lại thông tin khi xuất. Sau đó người mua hoặc số tiền thay đổi thì chuyển `needs_review`, không sửa hoá đơn cũ.
- MST chỉ dùng cho hoá đơn, tách khỏi CCCD.

**Đã duyệt 15/12/2026:** hoá đơn lấy theo giá trị booking (khách trả + kênh bù + thu thêm tại quầy), không theo từng lần tiền về. Kế toán còn phải xác nhận (câu 7).

[Đề xuất] Mọi khoản thu đều có trạng thái hoá đơn rõ ràng. Quy tắc xuất phải do kế toán xác nhận.

## 5. Khai báo lưu trú [Có]
- Khai **theo từng người**, không theo booking. Một booking có nhiều người, mỗi người gắn một phòng.
- Hồ sơ: họ tên, ngày sinh, giới tính, loại và số giấy tờ, quốc tịch, địa chỉ, điện thoại, giờ vào/ra, phòng.
- Trạng thái: `CHƯA KHAI`, `ĐÃ KHAI`, `ĐÃ KHAI — HỒ SƠ ĐÃ CẬP NHẬT`. Có danh sách trường còn thiếu.
- Lưu hash hồ sơ lúc khai (không lưu bản chụp, chủ dự án đồng ý 22/12/2026). Hồ sơ đổi sau đó thì tạo **lần khai** mới.

**Va chạm với nguyên tắc riêng tư:** `CLAUDE.md` (mục Riêng tư) ghi khách sạn thấy mã đơn, mã check-in và tên khách (biệt danh, không có thì họ tên); khi ẩn danh bật thì chỉ thấy mã và biệt danh. Thực tế lễ tân cần giấy tờ để khai lưu trú.
[Đề xuất] Lúc **đặt phòng** chỉ có biệt danh. Lúc **check-in** lễ tân mới nhập hồ sơ vào vùng riêng: mã hoá, phân quyền, ghi nhật ký người xem, có thời hạn lưu. LLM không được truy cập vùng này.
**Đã chốt 14/12/2026:** ẩn danh là **nút bật/tắt theo khách sạn**. Bật: như đề xuất trên. Tắt: khách sạn thấy đầy đủ thông tin khách ngay. Đã làm, xem mục 11 (Ẩn danh thông tin khách). **Chốt 15/12/2026:** có **hai nút bật/tắt độc lập**: một ở trang quản trị của khách sạn, một ở trang quản trị app Khách. Mỗi nút độc lập với nút kia. **Chốt 15/12/2026, theo khuyến nghị:** khách sạn chỉ thấy đầy đủ thông tin khách khi CẢ HAI nút đều tắt; chỉ cần một bên bật là ẩn.
- **Đã làm (`backend/src/privacy/`):** nút khách sạn `hotels.guest_anonymous`, nút app Khách `platform_settings.guest_app_anonymous`, **mặc định cả hai BẬT** (tài liệu chưa nói mặc định, chọn bên an toàn). Hàm quyết định `guestDetailsVisible`: đơn kênh `direct` (app Khách) chỉ hiện đủ khi cả hai tắt; đơn kênh khác (Zalo, OTA, tại quầy) **chỉ theo nút khách sạn** (tự chọn khi làm, chưa hỏi chủ dự án). Áp ở `GET /bookings`, `GET /bookings/:id`, `GET /rooms`: luôn có biệt danh, thêm `guestFullName` (null khi ẩn) và `guestAnonymous`. "Đầy đủ" trong `GET /bookings` và `GET /bookings/:id` hiện mới gồm họ tên; điện thoại và giấy tờ không có ở đó. Chúng nằm trong hồ sơ lưu trú (`stay_guests`, PR #91), đọc và sửa qua API ở "Đã làm 16/12/2026: lưu hồ sơ khai lưu trú" bên dưới, không qua danh sách đơn.
**Đã chốt 15/12/2026 (thay cho phần mã hoá ở đề xuất trên):** khách sạn thấy tên khách. Có biệt danh thì lấy biệt danh, không có thì lấy họ tên, kể cả tên từ email kênh. Họ tên và thông tin khách lưu **chữ thường, không mã hoá**, để kiểm tra và sửa thẳng trong database. Log và thông báo vẫn không chứa tên.
**Đã làm (PR #91, #94):** Giấy tờ: hồ sơ khách nhập theo lượt ở (thường lúc **check-in**) vào bảng `stay_guests`: lưu chữ thường, không mã hoá (chốt 15/12/2026), phân quyền theo mục 11, mỗi lần xem đầy đủ ghi `stay_guest.viewed`. **Chưa chốt:** thời hạn lưu và xoá theo thời hạn (xoá nhập nhầm đã làm, xem dưới). [Đề xuất] LLM không được truy cập bảng này.

**Đã làm 16/12/2026: lưu hồ sơ khai lưu trú** (`backend/src/stay/`, migration `ho-so-luu-tru`). Chưa gửi công an hay cổng nhà nước.
- Bảng `stay_guests`: mỗi dòng một người, gắn với một lượt ở (`booking_rooms`). Phòng, giờ vào/ra lấy từ lượt ở. Chuyển phòng thì hồ sơ đi theo cả chuỗi lượt (`moved_from_id`).
- Lưu **chữ thường, không mã hoá** (theo chốt 15/12/2026 ở trên), mỗi trường một cột có CHECK. Bảo vệ bằng phân quyền, nhật ký người xem và giới hạn người vào database.
- Trường (chỉ những gì mục này nêu, đều được bỏ trống): `fullName`, `birthDate` (YYYY-MM-DD), `gender` (`male`/`female`), `documentType` (`cccd`/`passport`/`other`), `documentNumber`, `nationality` (mã 2 chữ cái), `address` (một dòng), `phone`. Chỗ tài liệu chưa rõ chọn phương án thu ít nhất, **chưa chốt**: giới tính hai giá trị như giấy tờ, địa chỉ không tách cấp, không thu ảnh giấy tờ.
- API (quyền mục 11; khách đang ở = chuỗi lượt còn lượt `reserved`/`checked_in`; khách cũ = còn lại, chỉ chủ và quản lý): `GET /booking-rooms/:id/guests` (chỉ id, `missingFields`, không có dữ liệu khách, không ghi nhật ký xem), `POST /booking-rooms/:id/guests`, `GET /stay-guests/:id` (xem đầy đủ, **mỗi lần ghi `stay_guest.viewed`**), `PUT /stay-guests/:id` (thay cả hồ sơ, ghi `stay_guest.updated` kèm tên trường đổi). Lượt huỷ, không đến: `409` (`stay_not_open`). Nhật ký không chứa dữ liệu khách.
- **Ẩn danh (hai nút), chủ dự án TL "A" câu 63, 64:** khách **đang ở** thì ẩn danh không chặn, lễ tân vẫn xem, nhập, sửa, khai (xoá theo quyền mục 11). **Khách cũ** mà đơn đang ẩn danh thì máy chủ trả `404` như không tìm thấy cho danh sách, thêm, xem, sửa, khai, xoá (mọi vai trò, xét trước quyền, không ghi nhật ký xem); `POST /guest-lookup` không khớp giấy tờ, điện thoại của khách cũ đó, chỉ còn khớp biệt danh. Đơn nhiều phòng xét theo từng phòng.
- **Thời hạn lưu: chưa chốt**, không có xoá tự động.
- **Xoá hồ sơ nhập nhầm** (chủ dự án TL "A", 19/12/2026): `DELETE /stay-guests/:id` → `204`, chỉ Chủ (`StaffPolicy.deleteStayGuests`, không cấp riêng được). Xoá cứng và ghi `stay_guest.deleted` vào `audit_log` trong cùng transaction (chỉ mã hồ sơ, `bookingRoomId`, người xoá, thời điểm; không có dữ liệu khách, không có lý do). Hồ sơ đã đánh dấu khai: `409 stay_guest_declared` (lần khai chỉ thêm, **chưa chốt** cách xử lý). Khách sạn khác hoặc không có: `404`. Khách cũ mà đơn đang ẩn danh: cũng `404` (kể cả hồ sơ đã khai, không trả `409`), không xoá, không ghi nhật ký; khách đang ở vẫn xoá được.

**Đã làm 17/12/2026: trạng thái khai** (`backend/src/stay/`, migration `trang-thai-khai-luu-tru`, app Lễ tân). Không gửi gì ra ngoài: quầy khai ở nơi khác rồi bấm "Đã khai" trong app.
- Bảng `stay_declarations`: mỗi dòng một **lần khai** (ai, lúc nào, sha256 của hồ sơ lúc khai). Chỉ thêm. Trạng thái tính khi đọc: chưa có lần khai `not_declared` (CHƯA KHAI); hash hồ sơ hiện tại khớp lần khai cuối `declared` (ĐÃ KHAI); khác `outdated` (ĐÃ KHAI — HỒ SƠ ĐÃ CẬP NHẬT, khai lại thì thành lần khai mới).
- **Hai người cùng sửa một hồ sơ (23/12/2026):** `PUT /stay-guests/:id` và `POST /stay-guests/:id/declaration` nhận thêm `expectedUpdatedAt` (`updatedAt` của bản đang thấy, không bắt buộc). Hồ sơ đã đổi từ lúc đó: `409 stay_guest_changed`, không ghi đè, không ghi lần khai. Lưu lại đúng hồ sơ đang có vẫn `200`. App bản mới luôn gửi trường này nên **máy chủ phải lên trước app**. Thêm hồ sơ chờ lệnh huỷ đơn đang chạy rồi mới xét trạng thái. Tra khách cũ chỉ khớp hồ sơ của phòng đã nhận.
- API: `declarationStatus`, `declaredAt` thêm vào mọi phản hồi hồ sơ. `POST /stay-guests/:id/declaration` (bấm lại khi hồ sơ chưa đổi thì không ghi thêm; ghi `stay_guest.declared` kèm `again`, số trường còn thiếu, `past`). `GET /stay-declarations/pending?scope=current|past`: phòng đang có khách (hoặc đã trả, `past`) còn người chưa khai hoặc chưa nhập ai; chỉ mã đơn, mã phòng, thứ tự khách, trường còn thiếu, không có dữ liệu khách, không ghi nhật ký xem.
- Quyền (chủ dự án chốt 22/12/2026): theo "xem giấy tờ khách đang ở" (Chủ, Quản lý, Lễ tân; Kế toán không). Khách đã trả phòng thêm "xem giấy tờ khách cũ" (Chủ, Quản lý).
- Tự chọn khi làm, **chưa chốt**: chỉ đánh dấu được khi lượt ở đã check-in (theo mục 2 "bấm check-in ... người ở vào khai lưu trú"; chưa nhận phòng `409 stay_not_checked_in`); không bắt đủ trường mới cho khai (tài liệu không nêu); không lưu **bản chụp** hồ sơ, chỉ hash (tránh nhân đôi dữ liệu khách khi thời hạn lưu chưa chốt); không có hạn khai hay nhắc trễ (tài liệu không nêu); chưa có gỡ dấu "đã khai" bấm nhầm.

## 6. Nhân sự và việc khác [Có]
- Chấm công theo ngày trong tháng, có lưu bảng công cũ.
- Danh sách tặng quà cho khách.
- Công thức VAT tham chiếu sheet `CHI` (chi phí), nhưng sheet này **không có trong workbook**.

## 7. Điểm đau app phải giải quyết
1. **Giới hạn dòng:** DATA đặt trong vùng 2.080 dòng, dòng cuối đã dùng là 2.079.
2. **Chồng giờ:** 63 cặp lượt ở cùng phòng bị chồng giờ, sau khi đã loại đơn huỷ giữ tiền. Chưa rõ là đặt trùng thật hay ghi sai phòng/giờ.
3. **Dùng chung tài khoản:** gần như mọi thao tác nằm ở hai tài khoản, không biết nhân viên nào làm.
4. **Nhập muộn:** khoảng 18% booking từ tháng 10 được tạo sau giờ vào dự kiến. Nửa số booking được nhập trước giờ vào chưa tới 2 giờ.
5. **Dữ liệu tự do:** phòng, mã đơn, ghi chú gõ tay. Một booking nhiều phòng không có cấu trúc.
6. **Sao lưu thủ công:** phần lớn sheet là bản sao lưu ẩn, chứa lại toàn bộ thông tin khách.

## 8. Mô hình dữ liệu [Đề xuất]

| Bảng | Vai trò |
|---|---|
| `room_types`, `rooms` | Hạng và phòng |
| `bookings` | Nguồn, mã đơn kênh, trạng thái lưu trú; duy nhất theo (khách sạn, kênh, mã đơn) |
| `booking_rooms` | Mỗi phòng một dòng: hạng, phòng, giờ vào/ra dự kiến và thực tế |
| `room_availability` | Tồn theo hạng, block 30 phút |
| `payments` | Chỉ thêm; sửa bằng bút toán điều chỉnh |
| `payment_reviews` | Ghi nhận, thực nhận, lệch, người duyệt |
| `channels`, `channel_terms` | Hoa hồng, phí, kỳ đối soát theo ngày hiệu lực |
| `settlement_locks` | Kỳ đối soát đã khoá |
| `guests`, `booking_guests` | **Dự kiến, chưa làm.** Hồ sơ khách (chữ thường, không mã hoá), tách khỏi booking. Hiện hồ sơ lưu trú theo lượt ở nằm trong `stay_guests` (mục 5) |
| `stay_declarations` | Từng lần khai: người khai, thời điểm, sha256 của hồ sơ lúc khai (chưa lưu bản chụp, xem mục 5) |
| `invoice_events` | **Dự kiến, chưa làm.** Sự kiện hoá đơn và trạng thái |
| `expenses` | **Dự kiến, chưa làm.** Chi phí, VAT đầu vào |
| `staff`, `shifts`, `audit_log` | Đăng nhập riêng, ca làm, nhật ký (`shifts`: **dự kiến, chưa làm**) |

Chống đặt trùng có hai lớp: tồn theo **hạng** (`room_availability`) khi bán, và ràng buộc loại trừ theo **phòng + khoảng giờ** (`btree_gist`, đã bật) khi gán phòng.

**Đã làm (12/12/2026):** `hotels`, `room_types`, `rooms`, `channels`, `bookings`, `booking_rooms` và lớp chống trùng theo phòng. Xem `backend/db/migrations/`.
- Khoảng chiếm phòng = giờ vào dự kiến (đã nhận phòng thì lấy giờ đến thật) tới giờ ra (hoặc giờ trả sớm; trả muộn thì lúc trả thật, câu 103: A, xem "Dọn phòng sau khi khách trả") + phút dọn. Phút dọn do từng khách sạn tự cấu hình (`hotels.cleaning_minutes`, mặc định 0; chốt 14/12/2026). Xem và sửa bằng `/hotel/cleaning` và màn Cài đặt của app Lễ tân (mục 11).
  - Mỗi lượt ở chụp lại phút dọn lúc được thêm. Đổi cấu hình **không** làm dịch khoảng chiếm phòng hay tồn phòng của lượt đã có (kể cả khi dời giờ ra, nhận, trả phòng). Lượt thêm mới, lượt mở ra khi chuyển phòng và kết quả tra phòng trống dùng số mới.
  - Hệ quả: tăng phút dọn thì khách mới vẫn được xếp sát sau lượt cũ theo số phút cũ; giảm thì lượt cũ vẫn giữ phòng lâu hơn. Chủ dự án chưa chốt có cần áp lại cho đơn đã có không.
  - Tồn theo hạng tính theo block 30 phút, nên phút dọn lẻ (vd 10) vẫn làm hạng bận tới hết block; ràng buộc theo phòng thì tính đúng phút.
- Chuyển phòng giữa chừng = đóng lượt cũ, mở lượt mới trỏ về lượt cũ (`moved_from_id`). Báo cáo số lượt khách phải bỏ qua các lượt có `moved_from_id`.
- Biệt danh và họ tên không được chứa số điện thoại.
- Nhận phòng sau giờ ra bị từ chối (ràng buộc ở database); cách làm ở quầy xem "Hết giờ đặt mới đến" và "Khách đã ở xong" bên dưới. Giờ nhận phòng sớm hơn giờ đặt quá 1 ngày bị từ chối (trần kỹ thuật chống gõ nhầm).
- Trả phòng muộn luôn ghi nhận được, kể cả khi phút dọn sau lúc trả vướng khách kế tiếp (khi đó báo dọn gấp, xem "Dọn phòng sau khi khách trả"). Muốn ở thêm thì dời `ends_at`, database sẽ kiểm tra trùng lại.
- Sửa lượt đã chốt: xem "Sửa lượt ở đã chốt" ở mục 8 (chỉ sửa giờ; trạng thái, phòng chưa sửa được. API sửa lượt (amend) không đổi tiền, sửa tiền làm ở "Ghi giá và khoản thu tại quầy").

**Đã làm tiếp:** `room_availability` (tồn theo hạng, block 30 phút) và `BookingService` (tra phòng trống, giữ chỗ 10 phút, xác nhận, huỷ).
- Số đếm do trigger cập nhật cùng transaction với `booking_rooms`. Code **không tự cộng trừ** `booked`/`held`.
- Giờ lẻ chiếm trọn block: 14:10–16:05 tính là 14:00–16:30. Hai lượt nối nhau trong cùng một phòng thật chỉ tính là một phòng bận (`room_block_usage`).
- Code đổi trạng thái lượt ở phải khoá dòng `bookings` trước, rồi mới sửa `booking_rooms`, để tránh deadlock.
- Khách được nâng hạng thì tính vào hạng của phòng thật.
- **Đơn có giờ vào đã qua** (quầy, kênh nhập bù; làm 24/12/2026, migration `1798030000000_don-vao-lui-gio`): khoảng chiếm (tới giờ ra cộng phút dọn) còn kéo tới block đang chạy thì còn phòng hay không chỉ xét từ block đang chạy trở đi, bỏ qua các block đã kết thúc. Ví dụ hai phòng của hạng đều trả cách đây 70 phút, đơn vào từ 90 phút trước, ra sau 60 phút nữa: vẫn nhập được. Tra phòng (`findAvailability`) và trigger dùng cùng quy tắc.
  - Ở block đã kết thúc, trigger nới `total_rooms` vừa đủ cho lượt đó, nên số này có thể hơn số phòng thật và không hạ lại khi huỷ (nên sau đó đơn nằm trọn trong quá khứ ở khối ấy có thể lọt chốt "hết phòng"; chỉ ảnh hưởng lịch sử, không bán vượt); chỉ là lịch sử, không dùng để bán hay tính công suất. Từ block đang chạy, tổng và CHECK giữ nguyên (gồm phòng đang dọn, khách quá giờ).
  - Đơn chưa xếp phòng nằm trọn trong các block đã qua thì vẫn báo hết phòng khi hạng đã kín lúc đó, như trước.
  - Xếp phòng trước (`assign`) cho đơn này vẫn bị chặn nếu phòng có khách cũ trùng giờ vào đã đặt; bấm nhận phòng thẳng vào phòng đó thì được, vì lúc nhận tính từ giờ đến thật.
  - App Khách không đổi: không đặt được giờ đã qua.
- Giữ chỗ quá hạn được nhả khi có người tra phòng hoặc giữ chỗ tiếp theo, không cần worker.
- Cột `blocked` dành cho phòng bảo trì, chưa dùng (khoá tạm phòng cho app Khách dùng bảng `room_locks` riêng, xem "Khoá phòng và số phòng mở bán"). Không chừa phòng cho khách đêm (câu 4, chốt 14/12/2026): booking đêm nhập như mọi booking khác.

**Outbox:** mỗi lần booking được tạo hoặc đổi trạng thái, trigger ghi một dòng vào `outbox_events` trong cùng transaction. Đơn được bấm nhận cũng vậy (`booking.acknowledged`). Code **không tự ghi** bảng này.
- Sự kiện chỉ chứa ID, không có biệt danh. Gửi xong thì xoá dòng.
- `NotificationModule` rút sự kiện và báo cho quầy. Chỉ `ServerModule` (máy chủ) được nạp module này; lệnh chạy tay dùng `AppModule` để không rút mất sự kiện đơn.
- Một sự kiện có thể gửi hơn một lần, handler phải chịu được. Gửi lỗi thì thử lại mãi, cách nhau tối đa 5 giây.
- Nhận phòng, trả phòng, chuyển phòng: trigger trên `booking_rooms` ghi `booking.checked_in`, `booking.checked_out`, `booking.room_moved` (migration `bao-nhan-tra-phong`). Quầy chỉ tải lại danh sách, không reo chuông, không gửi push.

**Đã làm 15/12/2026:** tiền, điều khoản kênh, huỷ, no-show, tên khách (migration `tien-kenh-va-huy`).
- `bookings`: giá thật, khách sạn giảm, kênh bù. Database tự tính khách trả và gốc hoa hồng. Để trống = chưa biết, **không điền 0 thay cho chưa biết**.
  - `quoted_price_vnd` (16/12/2026): giá đã báo cho khách trên app, chụp lúc giữ chỗ. Chỉ để hiện, không dùng đối soát; đơn không qua app Khách để `NULL`. Xem mục 8, "Tìm phòng".
- `channel_terms`: hoa hồng, phí, kỳ, hạn huỷ theo khách sạn, kênh và ngày hiệu lực. Booking chụp lại hạn huỷ lúc tạo; hoa hồng lấy theo ngày ra.
  - **Nhập điều khoản (17/12/2026, API; có màn trên web quản trị, `admin_web/lib/ui/channel_terms_screen.dart`):** quản trị toàn hệ thống (`PlatformPolicy.manageChannelTerms`; chủ khách sạn không sửa được, chủ dự án chốt 22/12/2026). `GET /platform/hotels/:hotelCode/channel-terms` → `{ hotelCode, hotelName, today, terms: [{ channelCode, channelName, effectiveFrom, commissionBps, serviceFeeVnd, settlementCycle, freeCancelMinutes, current }] }`. `POST` cùng đường dẫn, gửi **đủ** sáu trường, `null` = chưa biết. Ghi `channel_terms.created` vào `platform_audit_log` (đích là khách sạn, chi tiết là dòng vừa thêm).
  - Vì view `booking_settlement` chọn điều khoản theo ngày ra của từng booking, **chỉ thêm dòng có hiệu lực từ ngày mai** (theo giờ khách sạn; hôm nay hoặc đã qua `409 terms_not_future`), không sửa, không xoá: booking đã ra giữ nguyên số. Trùng ngày của cùng kênh `409 terms_date_taken`. Booking đã đặt mà ra sau ngày hiệu lực thì tính theo dòng mới (đúng quy tắc "theo ngày ra"); hạn huỷ đã chụp lúc tạo không đổi. Chặn chỉ nằm ở API, database vẫn sửa trực tiếp được.
- `payments`: chỉ ghi tiền khách sạn thu, chỉ thêm. `booking` là tiền của đơn, `extra` là thu thêm tại quầy (không tính hoa hồng).
- View `booking_settlement`: đối soát từng booking. Chỗ chưa có quy tắc hoặc thiếu giá thì ra `needs_review`, không tự đoán.
- Thanh toán "giữ tiền huỷ" không phải trạng thái riêng: nó là cờ `non_refundable` kết hợp với `cancelled`/`no_show`.
- **Đánh dấu không hoàn tiền** (làm 17/12/2026, theo mục 12 "Huỷ": sheet có lệnh riêng khi nhập): `PUT /bookings/:id/non-refundable` `{ nonRefundable: true|false }`, quyền `markNonRefundable` (chủ, quản lý, lễ tân; chủ dự án chốt 22/12/2026). Đánh dấu được và bỏ được. Ghi `booking.non_refundable_updated` kèm `from`, `to`, trạng thái đơn; gửi lại đúng giá trị đang có thì không ghi. Không đổi trạng thái, phòng hay tiền đã thu; chỉ đổi cách `booking_settlement` xét đơn huỷ, không đến.
  - Chỉ đơn `confirmed`, hoặc `cancelled` sau khi đã xác nhận (`confirmed_at` có); đơn đang giữ, hết hạn, huỷ khi còn giữ chỗ: `409`. Không nhận đơn kênh `direct` (app Khách, cọc hoàn theo "Hoàn cọc") và `walk_in`: `400` (**tự chọn**, chưa hỏi chủ dự án). Các kênh khác theo cài đặt của Chủ (dưới).
  - **Kênh được áp dụng** (chủ dự án chốt 22/12/2026; bảng `hotel_non_refundable_channels`, migration `1797780000000`): Chủ bật/tắt từng kênh cho khách sạn mình, `GET /hotel/non-refundable-channels` → `[{ code, name, isActive, enabled }]`, `PUT /hotel/non-refundable-channels/:code` `{ enabled }` (chỉ Chủ, `manageNonRefundableChannels`); ghi `hotel.non_refundable_channel_updated` kèm kênh, giá trị cũ và mới (không đổi thì không ghi). **Chưa chỉnh thì mọi kênh được, kể cả kênh thêm sau**, trừ `direct`, `walk_in` không bao giờ bật được (`400`). Kênh đã tắt: đánh dấu thêm `409`; đơn đã đánh dấu trước đó giữ nguyên, vẫn bỏ được, bỏ rồi thì không đánh dấu lại được. Trigger trong database chặn mọi đường ghi cờ, kể cả lúc tạo đơn; đánh dấu và tắt kênh cùng lúc thì lượt sau chờ lượt trước. `GET /channels` trả thêm `nonRefundableAllowed`. App Đối tác: mục riêng trong "Cài đặt khách sạn" (chỉ Chủ).
  - `GET /bookings`, `GET /bookings/:id` trả thêm `nonRefundable` và `confirmedAt`. App Lễ tân: nút "Đánh dấu không hoàn tiền"/"Bỏ đánh dấu không hoàn tiền" ở chi tiết đơn (chủ, quản lý, lễ tân; ẩn khi kênh không bật và đơn chưa đánh dấu; hỏi lại trước khi gửi), đơn đã đánh dấu hiện dòng "Không hoàn tiền".
  - Đánh dấu lúc nhập đơn kênh: ô "Không hoàn tiền" trong form nhập đơn kênh (`apps/partner_app/lib/ui/channel_booking_dialog.dart`, chỉ hiện khi kênh được bật); app đánh dấu sau khi xác nhận đơn, và vẫn đánh dấu được ở chi tiết đơn.
- **Zalo, Facebook (và kênh nhắn tin khác, cờ `channels.is_messaging`) không hoàn tiền mà chưa thu** (câu 71, tự chọn theo khuyến nghị 23/12/2026; áp cho kênh nhắn tin thêm sau theo chốt 24/12/2026): khách huỷ hoặc không đến và chưa thu đồng nào của đơn thì `not_counted`, không vào doanh thu và số xuất hoá đơn. Có thu (kể cả một phần) thì tính cả giá trị đơn như trước. Đơn nhiều phòng, có phòng đã ở có phòng không đến, hoặc đơn chỉ có khoản thu thêm: `needs_review`. Các kênh khác không đổi.
- **Bên huỷ đơn** (câu 70, tự chọn theo khuyến nghị 23/12/2026): khi huỷ đơn kênh đã xác nhận, app Lễ tân hỏi "Khách huỷ" hay "Khách sạn huỷ" và gửi `POST /bookings/:id/cancel` `{ cancelledBy: 'guest'|'hotel' }` (cột `bookings.cancelled_by`; khách tự huỷ trên app thì máy chủ ghi `guest`). Đơn `direct`, `walk_in` không hỏi.
  - Khách sạn huỷ và không giữ tiền của khách (cả tiền đơn lẫn thu thêm; `direct` và kênh nhắn tin chỉ xét thu thêm khi đơn không hoàn tiền): `not_counted`, kênh không nợ, kể cả đơn không hoàn tiền. Khách sạn huỷ mà còn giữ tiền: đơn không hoàn tiền hoặc huỷ trễ thì `needs_review`, đơn thường huỷ đúng hạn thì vẫn `not_counted`. Khách huỷ hoặc chưa biết (`null`: đơn cũ, app bản cũ): tính như trước.
  - Chọn nhầm thì sửa ở chi tiết đơn: `PUT /bookings/:id/cancelled-by` `{ cancelledBy }`, quyền `markNonRefundable`, cảnh báo và chặn theo kỳ đối soát như đánh dấu không hoàn tiền, ghi `booking.cancelled_by_updated`.
  - Không đổi việc hoàn cọc: quầy huỷ thì cọc vẫn đánh dấu hoàn đủ như trước.
  - Đơn thuộc kỳ đối soát đã qua thì cảnh báo, kỳ đã khoá thì chặn: xem mục 3, "Đối soát G2J".
- No-show: lễ tân chốt từ giờ hẹn (`markNoShow`). Chủ dự án chốt 24/12/2026: chốt được từ giờ hẹn, không chờ tới giờ ra (câu 17, mục 10).
- Gia hạn tại quầy dùng `FrontDeskService.extend`, API là `POST /booking-rooms/:id/extend`; `suggestRooms` gợi ý phòng đang ở khi cùng khách có booking mới (so theo tên, lễ tân quyết định).
  - Riêng tư: đơn nào khách sạn không được thấy họ tên (ẩn danh, cùng quy tắc hai nút ở mục 5) thì chỉ so theo biệt danh, không lấy họ tên thay, ở cả đơn mới lẫn đơn đang ở. Không có biệt danh thì không gợi ý.

**Ghi giá và khoản thu tại quầy** (làm 16/12/2026, `backend/src/payment/`; app ghi thu `apps/partner_app/lib/ui/payments_dialog.dart`; duyệt chuyển khoản, mục 3):
- `GET /bookings/:id/payments` → `{ price, payments, collected: { bookingVnd, extraVnd } }`.
- `PUT /bookings/:id/price` gửi đủ `{ listPriceVnd, hotelDiscountVnd, channelDiscountVnd }` (số nguyên VND hoặc `null` = chưa biết; tổng giảm không quá giá). App không tự chia phần khách sạn giảm, kênh bù (câu 11, 12 mục 10 còn mở). Booking đã huỷ hoặc đã có khoản thu thì chỉ Chủ, Quản lý sửa giá; Lễ tân `403` (`price_locked`), kiểm dưới khoá booking. Nhật ký `booking.price_updated` kèm cũ và mới; không đổi thì không ghi. Gửi kèm `expected` (ba số đang thấy, tuỳ chọn): giá đã bị người khác sửa thì `409 price_changed`.
- `POST /bookings/:id/payments` `{ requestId, kind: booking|extra, method: cash|banking, amountVnd > 0 }`. Gửi lại cùng `requestId` trả lại khoản cũ, mã đã dùng cho khoản khác thì `409` (`request_id_reused`). Nhật ký `payment.recorded`.
- `POST /bookings/:id/payments/corrections` `{ requestId, correctsId, method, amountVnd > 0 }`: hoàn/sửa bớt, lưu dòng âm cùng loại với khoản gốc; vượt số đã thu `409` (`over_corrected`). Nhật ký `payment.corrected`.
- Booking đang giữ chỗ hoặc hết hạn giữ chỗ: `409` (`booking_not_payable`); booking đã huỷ vẫn ghi được. Tiền thu thêm (`extra`) không tính hoa hồng là theo view hiện có, câu 13 mục 10 vẫn chờ xác nhận.
- Khoản `banking` vào hàng chờ duyệt (mục 3), trừ khi khách đã check-in trước khi thanh toán (`backend/src/payment/payment-review.ts`); màn duyệt ở app Lễ tân (`payment_review_screen.dart`). Sửa giá sau khi đã có tiền chưa đưa booking về "Chờ duyệt lại".

**Khách ở quá giờ chưa trả phòng** (làm 16/12/2026; chủ dự án chốt giữ 24/12/2026, câu 29). Code: `backend/src/booking/overstay.ts`.
- Lượt `checked_in` đã qua giờ ra mà quầy chưa bấm trả phòng thì phòng coi như **còn bận tới khi bấm trả phòng**: tính từ bây giờ, giữ trước thêm 30 phút cộng phút dọn của lượt đó, làm tròn lên trọn block 30 phút. Thời gian trôi thì phần giữ trước dịch theo, từng block một.
  - 30 phút là số tự chọn, chỉnh bằng `OVERSTAY_HOLD_MINUTES` (0 đến 1440; 0 = chỉ giữ tới hết block đang chạy cộng phút dọn). Sai dạng thì backend không khởi động.
- Áp cho tra phòng trống của nhân viên (`GET /bookings/availability`) và app Khách (`roomsLeft`), và chặn mọi thao tác bán thêm của hạng: giữ chỗ (nhân viên, app Khách: `409 sold_out`), khách tại quầy, nhận phòng sớm hoặc vào phòng khác hạng, xếp phòng khác hạng, gia hạn, sửa giờ, chuyển phòng sang hạng khác. Báo lỗi như hết phòng.
- Chỉ chặn phần **bán thêm**. Trả phòng, huỷ, không đến không bao giờ bị chặn, kể cả khi hạng đang thiếu phòng.
- Chuyển phòng **cùng hạng** vẫn có thể bị chặn khi hạng đầy (tính cả phòng quá giờ): phòng cũ còn tính bận tới hết phút dọn ở block đang chạy, phòng mới bận từ bây giờ, nên block đó cần thêm một phòng. Database cũng chặn như vậy khi không có khách quá giờ.
- Không cần migration: không sửa `occupied` hay `room_availability`. Phần bận thêm được trừ lúc tra, và kiểm lại sau khi ghi trong cùng transaction (các dòng tồn phòng vừa tăng đã bị khoá, nên hai người bán cùng block vẫn xếp hàng như cũ).
- Chỉ tính lượt `checked_in`: lượt đã trả phòng, không đến, đã huỷ thì không giữ trước. Khách chưa tới giờ ra thì không giữ trước.
- Phòng khách quá giờ mà đã xếp cho lượt sau thì đếm cả hai (khách sau cần phòng khác cùng hạng), nên có thể báo hết sớm hơn thực tế.
- Khách quá giờ tự gia hạn thì phần giữ trước thành giờ đã bán, không đếm hai lần.
- Bấm trả phòng thì phần giữ trước hết; phòng còn bận tới lúc trả thật cộng phút dọn nếu hạng và phòng còn chỗ (câu 103: A), không thì báo dọn gấp.
- Chưa làm: phụ thu quá giờ; sơ đồ phòng và gợi ý phòng theo **từng phòng** vẫn chỉ nhìn khoảng chiếm đã ghi (nhận khách vào chính phòng đó thì database vẫn chặn vì phòng đang có khách).

**Khoá phòng và số phòng mở bán** (làm 19/12/2026, chủ dự án chốt quy tắc; migration `khoa-phong-so-mo-ban`, code `backend/src/booking/sale-limits.ts`, `room-sales.*`). Cả hai **chỉ chặn đơn mới của app Khách** (tra phòng `roomsLeft` và `POST /public/holds`). Quầy, kênh, khách tại quầy, tra phòng của nhân viên (`GET /bookings/availability`) và đơn đã có (kể cả chỗ app đang giữ) **giữ nguyên hành vi cũ**. Không dùng cột `room_availability.blocked` (cột đó chặn mọi kênh).
- **Khoá tạm từng phòng:** không có giờ kết thúc, mở khoá là bán lại ngay. Phòng đang khoá làm số app còn bán của hạng bớt 1, trừ ở block mà chính phòng đó đã có lượt ở chiếm (đã trừ qua tồn phòng, không trừ hai lần). Phòng ngừng hoạt động thì không tính.
  - `GET /room-locks` → `[{ roomId, roomCode, roomTypeId, roomTypeName, locked, lockedAt, lockedBy: { id, displayName } }]` (phòng đang khoá, theo mã phòng).
  - `PUT /room-locks/:roomId` khoá, `DELETE /room-locks/:roomId` mở; trả cùng dạng trên cho phòng đó (`locked` true/false), thêm `created` (true nếu vừa tạo khoá mới). Gọi lại khi đã ở trạng thái đó thì không đổi, không ghi nhật ký.
  - `POST /room-locks/:roomId/undo` body `{ lockedAt }`: hoàn tác đúng lần khoá vừa tạo. Chỉ mở khi khoá vẫn của người gọi và giờ khoá khớp đến mili-giây; khác thì `409`, không ghi nhật ký. Phòng khách sạn khác `404`. Nhật ký `room.locked`/`room.unlocked` (đích là phòng, kèm `roomCode`, `roomTypeId`).
- **Số phòng mở bán theo hạng:** lễ tân nhập N = số phòng còn bán được ngay lúc nhập, có mốc đầu và mốc cuối. Trong mốc: app bán `min(số mặc định, N − đơn app tạo SAU lúc nhập đang chiếm block đó − phòng khoá SAU lúc nhập còn trống ở block đó)`. Ngoài mốc hoặc chưa nhập: số mặc định = tồn thật trừ phòng khoá. N chỉ làm giảm, không bao giờ làm tăng số bán được.
  - Tính theo block 30 phút như tồn phòng (N là số phòng cùng lúc, không phải tổng số đơn trong mốc). Khung giờ nhiều block lấy số nhỏ nhất; mỗi block theo lần nhập **mới nhất** có mốc chạm block đó, nên đơn ghép hai mốc bị xét theo cả hai.
  - Đơn app huỷ, hết hạn giữ chỗ (kể cả quá hạn chưa dọn), đổi giờ thì số tự trả lại hoặc dịch theo giờ mới. Đơn app có trước lúc nhập, đơn quầy/kênh không trừ vào N (chỉ trừ vào số mặc định). Khoá có trước lúc nhập không trừ lần hai; mở khoá đó sau lúc nhập cũng **không** cộng vào N.
  - `GET /sale-caps` → `{ today, types: [{ roomTypeId, code, name, latest, enteredToday }] }`: `latest` là lần nhập gần nhất của hạng (`{ id, roomTypeId, rooms, startsAt, endsAt, createdAt, createdBy }`, `null` khi chưa nhập) để app điền sẵn; `enteredToday` theo ngày giờ khách sạn (`today`).
  - `POST /sale-caps` `{ roomTypeId, startsAt, endsAt, rooms }` → `201` lần nhập vừa ghi (dạng `latest`). Giờ kèm múi giờ; mốc cuối sau mốc đầu, dài tối đa 31 ngày, mốc cuối phải chưa qua; `rooms` 0–1000 (trần kỹ thuật, chưa chốt). Sai `400`, hạng khách sạn khác `404`. Chỉ thêm, không sửa hay xoá lần nhập cũ (muốn bỏ thì nhập số lớn cho mốc đó). Nhật ký `room_type.sale_cap_set` kèm `rooms`, `startsAt`, `endsAt`.
- Quyền cả hai: `manageRoomSales` (chủ, quản lý, lễ tân; kế toán không), kể cả xem danh sách.
- Đồng thời: giữ chỗ của app, khoá/mở khoá và nhập số đều khoá dòng hạng phòng trước khi ghi, nên xếp hàng với nhau; giữ chỗ kiểm lại số app còn bán sau khi ghi trong cùng transaction (`409 sold_out`). Mốc "lúc nhập" và giờ tạo đơn app lấy `clock_timestamp()` sau khi đã có khoá. Chống bán vượt tồn thật vẫn là ràng buộc CHECK của `room_availability`.
- Quầy/kênh nhập đơn hoặc xếp khách vào phòng đang khoá vẫn được (chủ dự án chốt giữ 24/12/2026). **Chưa chốt, đang giữ hành vi cũ:** đơn quầy không trừ N; `GET /rooms` chưa trả khoá/N; tra phòng của nhân viên cũng chưa hiện. Ô phòng (`room_board.dart`, biểu tượng ổ khoá) và sơ đồ theo giờ (`room_timeline.dart`, ổ khoá, sọc chéo) đã hiện khoá, chưa có N. Phòng khoá mà có khách quá giờ thì bị trừ cả hai (báo hết sớm hơn, không bán vượt).

**API cho nhân viên** (`backend/src/booking/booking.controller.ts`, quyền `operateBookings`):
- `GET /bookings/availability`, `POST /bookings` (giữ chỗ), `POST /bookings/:id/confirm`, `POST /bookings/:id/release-hold`, `POST /bookings/:id/cancel`, `POST /booking-rooms/:id/move`. (`GET /channels` cũng cho quầy đọc kênh.)
- Giờ gửi lên phải kèm múi giờ. Giữ chỗ, xác nhận, huỷ và chuyển phòng đều ghi nhật ký; bấm lại mà không đổi gì thì không ghi. Giữ chỗ tự hết hạn cũng không ghi.
- Huỷ chưa bắt ghi lý do.

**API tại quầy** (chủ dự án duyệt 14/12/2026, cùng quyền `operateBookings`):
- `GET /rooms` (sơ đồ phòng kèm trạng thái), `GET /bookings?from&to&status&unsettled&awaitingAck&limit&after`, `GET /bookings/:id`.
- `POST /booking-rooms/:id/assign`, `/check-in`, `/check-out`, `/extend`, `/no-show`, và `POST /bookings/walk-in`.
- `GET /booking-rooms/:id/room-suggestions`: phòng gợi ý cho lượt chưa xếp (`suggestRooms`), trả `roomId`, `roomCode`, không có tên khách. App Lễ tân đánh dấu phòng gợi ý trong hộp chọn phòng (chỉ phòng còn xếp được), không chọn hộ; không tải được thì bỏ qua gợi ý.
- **Không đến:** lễ tân tự chốt, từ giờ hẹn trở đi, phòng nhả ngay. Hệ thống không tự chuyển. Khách đến muộn vẫn nhận được nếu phòng còn trống và chưa hết giờ đặt.
- **Hết giờ đặt mới đến:** không nhận trên đơn cũ, chốt không đến rồi tạo lượt mới.
- **Khách tại quầy** dùng kênh `walk_in`. Tạo booking và nhận phòng trong một transaction.
- **Gia hạn** gửi giờ ra mới (`endsAt`), không gửi số giờ thêm. API áp dụng cho cả ba loại, kể cả khách đang quá giờ; app Lễ tân chỉ có nút "Thêm giờ" cho khách theo giờ, qua đêm và theo ngày dùng "Sửa giờ". Chưa tính phụ thu.
- **Mã đơn của mình** (`bookings.code`): 6 ký tự ngẫu nhiên, không có 0 O 1 I L, duy nhất trong khách sạn. Không phải mã bí mật; mã check-in là mã khác, xem API cho khách bên dưới.
- **Mã đơn của kênh:** nhập lúc xác nhận, không bắt buộc, chỉ cho kênh có `channels.has_external_code` (G2J và EZ). Trùng thì báo lỗi, kể cả khi đơn cũ đã huỷ. Quên nhập thì chủ, quản lý hoặc lễ tân bổ sung ở chi tiết đơn (nút "Bổ sung mã", `PUT /bookings/:id/external-code`) khi đơn đã xác nhận và chưa có mã; mã đã có thì không sửa được, nhật ký ghi `booking.external_code_added` không kèm mã.
- `unsettled=true` là booking còn lượt đã hết giờ mà chưa nhận hoặc chưa trả phòng.
- Không có tìm theo biệt danh ở server, vì địa chỉ URL bị ghi vào log.
- Thứ tự khoá: `bookings` → `booking_rooms` → `room_types` (theo id) → tồn phòng. `booking_acks` chỉ được đụng sau khi đã khoá `bookings`.

**Nhận đơn** (chủ dự án duyệt 14/12/2026; thiết kế đầy đủ, gồm phần báo lại sau 60 giây: `docs/thiet-ke-nhan-don.md`):
- Nghĩa là *một nhân viên đã thấy đơn*. Không đổi hiệu lực của đơn. Không ai nhận thì đơn vẫn giữ phòng, không tự huỷ, và chưa hiện cho khách.
- Chỉ đơn có `bookings.needs_ack = true` mới chờ nhận. Code tạo đơn thay khách phải đặt cờ này ngay khi `INSERT`; **không nhận từ client**. Đơn nhân viên nhập và khách tại quầy để `false`. Hiện chỉ giữ chỗ của app Khách (`POST /public/holds`) đặt `true`; API cho khách không trả `ack` hay tên nhân viên.
- Bảng `booking_acks`: `waiting` → `acknowledged` hoặc `closed` (huỷ khi chưa ai nhận), không quay lại. Trigger mở dòng chờ lúc đơn `confirmed`, hẹn 60 giây (`escalate_at`), và đóng khi huỷ. Code không tự mở hay đóng.
- `POST /bookings/:id/acknowledge`, quyền `operateBookings`, không có body. Trả `bookingId`, `acknowledgedAt`, `acknowledgedBy` (`id`, `displayName` của nhân viên). Người bấm sau vẫn được `200` kèm người đã nhận trước. `409` nếu đơn chưa xác nhận, đã huỷ, hết hạn hoặc không cần nhận.
- Xếp phòng, nhận phòng hoặc chốt không đến thành công thì tự tính là đã nhận.
- Danh sách và chi tiết booking có `ack`: `null` (không cần nhận hoặc chưa xác nhận), hoặc `status`, `waitingSince`, `acknowledgedAt`, `acknowledgedBy`. App chỉ reo khi `ack.status = 'waiting'`.
- `GET /bookings?awaitingAck=true` là đơn đang chờ nhận, không cần `from`, `to`.
- Nhật ký `booking.acknowledged` ghi số giây đã chờ và cách nhận (`button`, `room_assigned`, `checked_in`, `no_show`).

**API cho khách** (app Khách, không đăng nhập; `backend/src/booking/guest.*`):
- Định danh bằng header `x-device-key`: 32 byte ngẫu nhiên, base64url (chốt 14/12/2026). Máy chủ chỉ lưu bản băm; thiếu hoặc sai dạng trả 401, đơn của mã khác trả 404.
- `POST /public/holds` `{ hotelId, roomTypeId, stayType, startsAt, endsAt }`, `DELETE /public/holds/:id`, `POST /public/holds/:id/confirm` `{ nickname }` (gọi lại được; đơn đã xác nhận rồi bị huỷ thì trả đơn đã huỷ), `GET /public/bookings`, `POST /public/bookings/:id/cancel`.
- Lỗi có `errorCode`: `device_key_required`, `sold_out`, `invalid_window`, `hold_expired`, `invalid_nickname`, `not_cancellable`, `hotel_not_found`, `booking_restricted`, `too_many_bookings`.
- **Giới hạn đơn của một máy** (câu 75, tự chọn theo khuyến nghị 23/12/2026): mã máy đang có từ 3 đơn đã xác nhận mà chưa nhận phòng và chưa qua giờ ra, tính ở mọi khách sạn, thì `POST /public/holds` trả `409` (`too_many_bookings`). Đơn đã nhận phòng, đã huỷ hoặc bị chốt không đến không tính. Chỗ đang giữ vẫn nhận lại, xác nhận được. Chỉnh bằng `GUEST_MAX_UPCOMING_BOOKINGS` (`0` là tắt). Không chặn được người đổi mã máy liên tục. Code: `backend/src/booking/guest-booking-limit.ts`.
- **Chặn đặt ảo** (chủ dự án: làm theo mô hình app hiện tại, ưu tiên G2J; Go2Joy khoá tài khoản và có trả trước, mình chưa có thanh toán nên chỉ làm phần khoá): mã máy bị quầy chốt không đến từ **N** đơn trong **D** ngày thì `POST /public/holds` trả `403` (`booking_restricted`), câu báo lịch sự, không nói lý do hay số lần. Code: `backend/src/booking/guest-no-show.ts`.
  - Mặc định N = 2, D = 90 (chủ dự án chốt giữ 24/12/2026). Chỉnh bằng `GUEST_NO_SHOW_LIMIT` (N, `0` là tắt) và `GUEST_NO_SHOW_DAYS` (D, từ 1 đến 3650); sai dạng thì backend không khởi động.
  - Đếm đơn từ app của mã máy ở mọi khách sạn, theo giờ hẹn của lượt bị chốt `no_show`. Không tính đơn đã huỷ, đơn nhân viên nhập hay kênh khác. Chốt không đến rồi khách vẫn tới nhận phòng thì không tính. Hết D ngày thì tự mở lại.
  - **Mở tay = xoá nợ** (câu 62, TL: A, 21/12/2026): quản trị toàn hệ thống dùng màn "Mở chặn" ở web quản trị, hoặc gọi `POST /platform/guest-devices/unblock` `{ hotelCode, bookingCode }` với mã đơn của một đơn từ máy đó (mã đơn chỉ duy nhất trong một khách sạn nên cần mã khách sạn); máy chủ tự tra mã máy từ đơn, không nhận và không trả mã máy. Ghi mốc vào `guest_no_show_resets` (`device_hash`, `reset_at`, migration `1797770000000`); từ đó chỉ đếm lượt không đến có giờ hẹn **sau** mốc, tái phạm vẫn bị chặn lại. **Không đổi trạng thái `no_show`** nên tiền và báo cáo không đổi. Trả `{ bookingId, noShows, resetAt }` (`noShows` = số lượt đang bị đếm ngay trước khi xoá nợ). Ghi `guest_device.no_show_reset` vào `platform_audit_log`, chỉ có mã đơn và số lượt (không tên, điện thoại, mã băm). Không có đơn `404` (`booking_not_found`); đơn không từ app `409` (`not_guest_app_booking`). Quyền `PlatformPolicy.resetGuestNoShows`: chỉ quản trị hệ thống, vì lượt đếm tính ở mọi khách sạn (tự chọn, chưa hỏi chủ dự án).
  - Chỉ chặn giữ chỗ mới: chỗ đang giữ gửi lại vẫn nhận lại được, xác nhận được; đơn đã có vẫn xem, huỷ được.
  - Chỉ hạn chế một phần: xoá app hoặc xoá dữ liệu app là thành máy mới, không còn lịch sử.
  - **Điểm mở rộng cọc/OTP** (chủ dự án yêu cầu làm sẵn, **mặc định tắt**; code `backend/src/booking/guest-verification.ts`): thay vì chặn hẳn, máy bị chặn có thể giữ chỗ nếu gửi bằng chứng đã cọc hoặc đã nhập OTP trong header `x-guest-verification`. Tắt (`GUEST_VERIFICATION_MODE` trống hoặc `off`) thì y như trên, header bị bỏ qua.
    - Bật: `GUEST_VERIFICATION_MODE=otp` hoặc `deposit`, kèm `GUEST_VERIFICATION_PROVIDER`; `deposit` bắt buộc `GUEST_DEPOSIT_VND` (không có số mặc định, chủ dự án tự đặt). Sai dạng thì backend không khởi động.
    - Bật mà thiếu hoặc sai bằng chứng: `403` (`verification_required`) kèm `verification: { kind: 'otp' }` hoặc `{ kind: 'deposit', amountVnd }`, không nói lý do hay số lần. Máy không bị chặn thì không cần gì.
    - Hiện chỉ có nhà cung cấp giả `fake` (nhận bằng chứng `fake-ok` hoặc `fake-ok-<chữ, số, -, _>`, không gửi OTP, không thu tiền), chỉ nhận khi `NODE_ENV` là `development` hoặc `test`; khác hoặc thiếu `NODE_ENV` thì backend không khởi động.
    - **Kiểm và tiêu tách riêng** (đã làm, sẵn cho nhà cung cấp thật): `hold` kiểm bằng chứng với nhà cung cấp **trước** khi mở transaction có khoá theo máy (máy chỉ được gọi khi gửi bằng chứng và đang bị chặn); trong transaction chỉ tra kết quả. Nhà cung cấp trả mã tham chiếu ổn định (mã giao dịch cọc, mã phiên OTP); bản băm của mã này được ghi vào bảng `guest_verifications` gắn với chỗ giữ mới, **trong cùng transaction** tạo chỗ giữ. Mỗi bằng chứng chỉ gắn với một chỗ giữ: gửi lại đúng chỗ đang giữ thì nhận lại chỗ cũ, không tiêu thêm, **không gọi nhà cung cấp và không tốn lần thử** (máy chủ tìm chỗ cũ trước khi kiểm; chỗ cũ vừa hết hạn đúng lúc đó thì máy bị chặn nhận `403` như thiếu bằng chứng, gửi lại thì được kiểm bình thường); dùng cho chỗ khác hay máy khác thì `403` (`verification_required`), chỗ cũ còn nguyên. Riêng **cọc** (không phải OTP) của chỗ giữ hết hạn hoặc bị nhả (`expired`) thì dùng lại được cho chỗ giữ mới của cùng máy, cùng khách sạn (bảng `guest_verification_moves` ghi dấu vết). Cọc của đơn đã xác nhận hoặc đã huỷ thì không bao giờ dùng lại, xem "Hoàn cọc" dưới.
    - **Hoàn cọc** (chủ dự án chốt, ghi ngày 16/12/2026): **khách sạn huỷ chỗ thì hoàn đủ cọc; khách tự huỷ đơn thì theo hạn huỷ đã chốt** (hạn huỷ chốt 14/12/2026: huỷ được tới hết giờ trả phòng khi chưa nhận phòng, xem dưới). Hệ thống **chỉ đánh dấu** cọc cần hoàn, **không hoàn tiền thật**: chưa có nhà cung cấp, chưa có nơi lưu tiền cọc.
      - Đánh dấu ở bảng `guest_verifications` (`refund_reason`, `refund_marked_at`), **trong cùng transaction** đổi đơn sang `cancelled`. Số cần hoàn là `amount_vnd` (số cọc lúc tiêu), hoàn đủ. Mỗi cọc đánh dấu một lần.
      - `hotel_cancelled`: quầy huỷ (`POST /bookings/:id/cancel`) hoặc bỏ chỗ đang giữ (`POST /bookings/:id/release-hold`) của đơn có cọc. Riêng chỗ giữ của app **đã quá 10 phút mà chưa được dọn** (còn `held`): quầy huỷ hay bỏ thì đơn thành `expired` như chỗ giữ hết hạn, **không đánh dấu hoàn**, cọc nằm chờ khách dùng lại.
      - `guest_cancelled`: khách huỷ trên app (`POST /public/bookings/:id/cancel`). Máy chủ chỉ cho huỷ trong hạn huỷ, nên mọi lần khách huỷ được đều trong hạn và được đánh dấu hoàn đủ (chưa có phí huỷ).
      - **OTP không phải tiền, không bao giờ đánh dấu** (database chặn: dòng không có `amount_vnd` thì không có lý do hoàn).
      - Cọc đã gắn đơn bị huỷ không dùng lại cho chỗ giữ khác (dùng lại chỉ nhận chỗ cũ `expired`; cọc đã đánh dấu hoàn cũng bị loại thêm một lần).
      - **Chưa chốt, không đánh dấu** (hỏi chủ dự án): đơn có lượt đã bị chốt **không đến** (kể cả khi quầy huỷ đơn sau đó); chỗ giữ **hết hạn hoặc khách tự nhả** mà không giữ lại (cọc nằm chờ dùng lại, không tự hoàn); khách huỷ khi đơn **chưa được quầy nhận** hiện vẫn tính như khách huỷ trong hạn (nhận đơn không đổi hiệu lực của đơn), chủ dự án muốn khác thì phải chốt; có phí huỷ hay hoàn một phần không.
    - Nhà cung cấp lỗi hoặc không trả lời trong **10 giây** (`PROVIDER_TIMEOUT_MS`, số tự chọn, chủ dự án chưa chốt; quá hạn thì huỷ lời gọi, kết quả về muộn bị bỏ qua): `503` (`verification_unavailable`), app gửi lại được; không bao giờ coi là hợp lệ. Lỗi phía nhà cung cấp **không tính** vào số lần thử (sự cố ngắn không khoá khách), nhưng có **trần lỗi riêng** `GUEST_VERIFICATION_MAX_PROVIDER_ERRORS` lần trong cùng cửa sổ (mặc định 10, từ 0 đến 1000; `0` = lỗi luôn tính như một lần thử). Quá trần thì lỗi lại tính như một lần thử, nên mỗi máy gọi nhà cung cấp tối đa `MAX_ATTEMPTS + MAX_PROVIDER_ERRORS` lần mỗi cửa sổ, cố tình gây lỗi cũng không thử vô hạn được. Nhà cung cấp thật phải trả "sai" (không ném lỗi) cho bằng chứng sai, không tồn tại hay sai dạng. Nhà cung cấp giả: bằng chứng `fake-loi` hoặc `fake-loi-<...>` giả lỗi. **Số mặc định là số tự chọn, chủ dự án chưa chốt.**
    - **Giới hạn số lần thử theo máy:** mỗi lần gọi nhà cung cấp tính một lần (cả đúng lẫn sai; lỗi phía nhà cung cấp thì xem trên). Quá `GUEST_VERIFICATION_MAX_ATTEMPTS` lần (mặc định 5, từ 1 đến 1000) trong cửa sổ cố định `GUEST_VERIFICATION_WINDOW_MINUTES` phút (mặc định 60, từ 1 đến 10080) thì không gọi nhà cung cấp nữa, trả `403` (`verification_required`) như bằng chứng sai, không nói còn mấy lần. Hết cửa sổ thì thử lại được. **Số mặc định là số tự chọn, chủ dự án chưa chốt.** Lưu ở bảng `guest_verification_attempts` (chỉ bản băm mã máy). Vẫn có giới hạn 20 lần mỗi phút theo IP như mọi lần giữ chỗ.
    - Chưa có: nhà cung cấp thật, nơi lưu tiền cọc, hoàn cọc thật (mới đánh dấu cần hoàn, xem trên), API gửi OTP. Chưa chốt chọn cọc hay OTP, số tiền, cọc về đâu: hỏi chủ dự án.
- Giữ chỗ mới chỉ nhận ở khách sạn nhận đặt (cùng điều kiện với tìm phòng, `backend/src/booking/guest-hotel.ts`); không có hoặc không nhận đặt đều trả `404` (`hotel_not_found`). Chỗ đang giữ và đơn đã có không bị ảnh hưởng khi khách sạn thôi nhận đặt: gửi lại đúng chỗ đang giữ vẫn nhận lại chỗ đó; nhả, xác nhận, huỷ vẫn được.
- Kênh luôn là `direct`. Khung giờ theo quy tắc nhận khách của từng khách sạn (mục 1, mục 11); "Qua đêm" luôn vào trễ nhất 03:00. "Theo ngày" trên app chỉ một đêm.
- Mỗi máy một chỗ đang giữ: giữ chỗ khác thì chỗ cũ được nhả. Giữ chỗ giới hạn 20 lần mỗi phút theo IP.
- Giới hạn tần suất các API còn lại của khách, mỗi phút theo IP (IPv6 theo dải /64), đếm riêng từng API: nhả, xác nhận, huỷ **120 lần**; xem danh sách đơn **300 lần**; quá thì `429`. Lần gọi thiếu hoặc sai mã máy cũng tính. Để rộng vì nhiều khách dùng 4G chung một IP; app không hỏi định kỳ, chỉ tải lại khi mở tab, mở lại app và sau khi xác nhận hoặc huỷ. **Số tự chọn, chủ dự án chưa chốt.** Máy chủ đứng sau reverse proxy phải khai `TRUST_PROXY`, không thì mọi khách bị đếm chung một IP.
- Huỷ được khi chưa nhận phòng và chưa qua giờ ra. Chưa thu tiền nên chưa có phí. Hạn huỷ: chủ dự án chốt 14/12/2026 giữ như hiện tại (huỷ tới hết giờ trả phòng khi chưa nhận phòng). Lượt đã bị quầy chốt **không đến** cũng chặn khách huỷ (`409` `not_cancellable`). Hệ quả: khách không đến mà quầy **chưa chốt** không đến thì vẫn tự huỷ được tới hết giờ trả phòng, và nếu đơn có cọc thì được đánh dấu **hoàn đủ** (`guest_cancelled`). Chủ dự án muốn khác thì phải chốt.
- **Mã check-in** 6 chữ số, cấp cho đơn từ app **lúc xác nhận** (giữ chỗ chưa có mã); quầy thấy ở `checkinCode` trong `GET /bookings`. Duy nhất trong các đơn `confirmed` của khách sạn: đơn huỷ vẫn hiện mã cũ nhưng mã có thể cấp lại, nên tìm theo mã phải bỏ qua đơn đã huỷ. Đơn đã trả phòng hoặc không đến vẫn giữ mã. Thử 20 lượt không ra mã trống thì trả `503` (`checkin_code_unavailable`), chỗ vẫn giữ, gọi lại được.
- Đơn khách đang giữ chỗ trên app thì chỉ khách xác nhận được: quầy gọi `POST /bookings/:id/confirm` nhận `409` (chủ dự án chốt 14/12/2026). Quầy vẫn huỷ được.
- **Tìm phòng** (chỉ đọc, `x-device-key` không bắt buộc; `backend/src/booking/guest-catalog.*`):
  - `GET /public/areas` → `[{ id, name }]`: khu vực có ít nhất một khách sạn nhận đặt, theo `areas.sort_order`. Khách chọn tay, máy chủ không nhận và không lưu vị trí khách.
  - `GET /public/rules` → mức quy tắc nhận khách mặc định `{ maxHours, bookableDays, dayLastStartHour }`, để app hiện ô chọn giờ trước lần tìm đầu (khách sạn có thể đặt mức riêng, xem `rules` ở `/public/hotels`).
  - `GET /public/hotels?areaId&stayType&startsAt&endsAt` → `[{ id, name, areaId, areaName, distanceKm, address, lat, lng, phone, stayTypes, rules: { maxHours, bookableDays, dayLastStartHour }, fromPriceVnd, roomsLeft }]`. Còn phòng xếp trước, rồi theo tên. Khu vực không có hoặc trống thì `[]`.
  - `address`, `lat`, `lng`, `phone` là thông tin công khai của khách sạn để khách tìm đường và gọi, chưa nhập thì `null` (`lat`, `lng` luôn đủ cả cặp). Đơn của khách (`GET /public/bookings`, xác nhận) trả cùng dữ liệu ở `hotelAddress`, `hotelLat`, `hotelLng`, `hotelPhone`. App Khách không có số thì ẩn nút Gọi.
  - `GET /public/hotels/:id/offers?stayType&startsAt&endsAt` → `[{ roomTypeId, name, description, amenities, roomsLeft, priceVnd }]`, gồm cả hạng đã hết. Khách sạn không có hoặc không nhận đặt: `404` (`hotel_not_found`).
  - Chưa có dữ liệu nên trả rỗng, không bịa: `distanceKm` là khoảng cách từ tâm khu vực tới khách sạn (haversine, 1 chữ số thập phân; chốt 21/12), `null` khi khu vực hoặc khách sạn chưa có toạ độ (cột `areas.center_lat/center_lng`, `hotels.lat/lng`, quản trị toàn hệ thống nhập ở web quản trị; chưa có dữ liệu thật); không dùng vị trí khách; `description` là `""`, `amenities` là `[]` khi khách sạn chưa nhập.
  - **Mô tả và tiện ích của hạng** (chữ tự do, app Khách hiện ở trang khách sạn): mô tả tối đa 500 ký tự, được xuống dòng; tiện ích tối đa 20 mục, mỗi mục 40 ký tự, mục trùng (không kể hoa thường) giữ một, mỗi mục phải có ít nhất một chữ hoặc số. Chủ, Quản lý nhập ở app Đối tác, màn "Hạng phòng và phòng" > "Mô tả và tiện ích" (`PATCH /hotel/room-types/:id` với `name`, `description`, `amenities`; trường không gửi giữ nguyên, rỗng là xoá; `expected` `{ description, amenities }` là bản người sửa đang thấy, đã khác thì `409` `room_type_info_changed` để hai người không sửa đè nhau (app cũ không gửi thì không so); quyền `manageRooms`; nhật ký `room_type.updated` kèm cũ và mới). Đọc lại ở `GET /hotel/room-rates`. Có vài gợi ý sẵn (Máy lạnh, Wi-Fi, TV...), app Khách hiện biểu tượng riêng cho các nhãn đó. Cột `room_types.description`, `amenities`, database có CHECK (migration `mo-ta-hang-phong`). Máy chủ không kiểm duyệt nội dung chữ.
  - **Giá** lấy từ bảng `room_type_rates` (giá thường, mỗi hạng một dòng, số nguyên VND): theo giờ = gói giờ đầu (`hour_first_hours`, `hour_first_vnd`) + mỗi giờ thêm (`hour_extra_vnd`); qua đêm `night_vnd`, theo ngày `day_vnd` (một đêm). Hạng chưa có dòng giá thì `priceVnd` là `null`. `fromPriceVnd` = giá thấp nhất trong các hạng còn phòng; các hạng còn phòng đều chưa có giá thì `null` (không lấy giá của hạng đã hết); không hạng nào có giá thì `null`. Code: `backend/src/booking/room-rate.ts`, chỉ dùng cho app Khách.
  - Hai quy tắc **tự chọn, chưa chốt** (chủ dự án chưa xác nhận): khách sạn hết phòng mọi hạng thì `fromPriceVnd` lấy giá thấp nhất trong mọi hạng; theo giờ mà có giờ lẻ thì làm tròn lên một giờ (app Khách hiện chỉ gửi giờ chẵn).
  - **Giá đã báo chụp vào đơn** (làm 16/12/2026, migration `gia-da-bao`; phương án tự chọn theo hướng an toàn, chủ dự án đổi được): `POST /public/holds` tính giá bằng đúng hàm của tìm phòng và ghi vào `bookings.quoted_price_vnd`, trả lại trong `priceVnd`. Gửi lại đúng chỗ đang giữ, xác nhận, xem đơn (`GET /public/bookings`) đều trả số đã chụp; đổi bảng giá sau khi giữ không làm dịch đơn. Hạng chưa có giá lúc giữ thì `null`. Đơn từ kênh, đơn quầy nhập, khách tại quầy và đơn cũ để `null`. Quầy xem ở `quotedPriceVnd` của `GET /bookings`, `GET /bookings/:id`.
    - Đây là **giá đã báo, chỉ để hiện**: không ghi vào `list_price_vnd` (giá thật dùng đối soát), không ghi `booking_rooms.price_vnd`, không tạo khoản thu. Chưa làm thu tiền.
    - **Chưa chốt, để trống** (không tự đặt quy tắc): phụ thu quá giờ, tiền gia hạn, giá khi quầy chuyển phòng hay dời giờ (số đã báo giữ nguyên). Giá đã báo có thể khác tiền thực thu.
  - **Giá riêng** (chủ dự án chốt 24/12/2026): khung giờ, thứ trong tuần, ngày lễ đè giá thường (`room_rate_rules`, `GET/POST/PUT/DELETE /hotel/rate-rules`, sửa và xoá gửi `expectedUpdatedAt` (xoá: ở query), luật đã đổi thì `409 rate_rule_changed`; Chủ, Quản lý sửa; app Đối tác: Bảng giá > Giá riêng). Khớp theo **giờ nhận phòng**, cả lượt một giá. Giá theo ngày cụ thể thắng giá theo thứ/khung giờ; cùng nhóm thì có khung giờ, khung ngắn hơn, tạo sau thắng. Khung qua nửa đêm xét theo ngày bắt đầu; luật không có khung giờ xét theo ngày lịch (khách vào 00:30 Chủ nhật không tính giá thứ Bảy). Chỉ áp cho giá app Khách; đơn đã giữ không đổi; hạng chưa có giá thường vẫn không có giá.
  - Chưa có: phụ thu quá giờ, tiền gia hạn (quầy nhập tay). Khách sạn tự sửa giá thường qua `PUT /hotel/room-rates/:roomTypeId` (mục 11). Dữ liệu mẫu có **giá ảo** cho khách sạn `MAU`. `rules` là quy tắc nhận khách của khách sạn đó (chưa sửa thì là mặc định ở mục 1), `stayTypes` luôn đủ ba loại.
  - Khung giờ kiểm như lúc giữ chỗ, theo múi giờ khách sạn; sai thì `400` (`invalid_window`). Với danh sách: chỉ báo lỗi khi khung giờ sai với mọi khách sạn trong khu vực.
  - **Khách sạn nhận đặt** = đã gán khu vực (`hotels.area_id`, NULL là chưa lên app), đã có mã khách sạn, có ít nhất một phòng đang hoạt động và một nhân viên đang làm có quyền nhận đơn (chủ, quản lý, lễ tân). Hạng không còn phòng hoạt động nào thì không hiện.
  - `roomsLeft` tính như `GET /bookings/availability` (kể cả phút dọn phòng), nhưng không ghi gì: chỗ giữ quá hạn mà chưa được nhả vẫn được cộng trả lại. `roomsLeft` của khách sạn là tổng các hạng.
  - `hotels`, `offers` nhận thêm `x-device-key` (không bắt buộc, sai dạng thì bỏ qua, không lưu, không log): máy đang giữ đúng hạng, loại ở và khung giờ đang xem thì chỗ đó được tính lại là còn phòng, vì giữ lại sẽ nhận đúng chỗ cũ. Chỗ giữ ở khung giờ khác thì không cộng.
  - Không trả mã khách sạn, múi giờ, phút dọn phòng, số phòng của hạng hay mã phòng.
  - Giới hạn 60 lần mỗi phút theo IP, đếm riêng từng API. `areas` cho lưu tạm 5 phút; `hotels`, `offers` thì `no-store`.
  - Khu vực nằm ở bảng `areas`. Dữ liệu mẫu (`npm run db:seed`) có 5 khu vực và gán khách sạn `MAU` vào Quận 1; khách sạn này chỉ hiện sau khi đã tạo chủ (`npm run staff:owner`).
  - **Quản trị khu vực, phương án B (chủ dự án chốt 15/12/2026):** khu vực là dữ liệu chung.
    - Chỉ **quản trị toàn hệ thống** (xem mục 11, "Quản trị toàn hệ thống") tạo, đổi tên, đổi thứ tự: `GET/POST /platform/areas`, `PATCH /platform/areas/:id` (`name`, `sortOrder`, `centerLat`, `centerLng`). Toạ độ tâm khu vực không bắt buộc, gửi đủ cả cặp; cả hai `null` là xoá. Mỗi thay đổi ghi `area.created`/`area.updated` vào nhật ký hệ thống `platform_audit_log` (kèm giá trị cũ và mới; không đổi gì thì không ghi). Tên khu vực duy nhất toàn hệ thống, trùng thì `409` (`area_name_taken`). `DELETE /platform/areas/:id` xoá khu vực chưa có khách sạn nào gắn (còn gắn thì `409` `area_in_use`), ghi `area.deleted`.
    - Toạ độ, địa chỉ, **số điện thoại công khai** của khách sạn (câu 93, 24/12/2026): cũng chỉ quản trị toàn hệ thống đặt, `GET /platform/hotels` (`code`, `name`, `areaName`, `lat`, `lng`, `address`, `phone`), `PUT /platform/hotels/:hotelCode/location` (`lat`, `lng`, đủ cả cặp; cả hai `null` là xoá, cả hai vắng mặt là giữ nguyên; `address` một dòng tối đa 300 ký tự, `phone`: vắng mặt là giữ nguyên, rỗng hoặc `null` là xoá). `phone` nhận số Việt Nam: di động 10 số, máy bàn 11 số kèm mã vùng, 1800/1900 (8 hoặc 10 số); máy chủ bỏ dấu ngăn, đổi `+84` về `0` rồi lưu chỉ chữ số (cột `hotels.phone`). Đây là số của khách sạn, không phải số nhận tin của lễ tân và không phải số của khách. Ghi `hotel.location_updated` kèm giá trị cũ và mới; không đổi gì thì không ghi.
    - **Chủ khách sạn** (`assignHotelArea`) chỉ xem danh sách `GET /areas` và gán, gỡ khu vực cho khách sạn mình: `GET/PUT/DELETE /hotel/area`; ghi `hotel.area_assigned`/`hotel.area_unassigned` vào nhật ký khách sạn. `POST /areas`, `PATCH /areas/:id` cũ đã bỏ.
- Chưa có: phụ thu quá giờ, tiền gia hạn, đặt cọc.

**Kênh báo đơn cho quầy:** WebSocket `/front-desk` (chạy thật phải là `wss://`), quyền `operateBookings`. Mỗi tin là JSON `{ event, data }`. Code: `backend/src/notification/`.
1. Nối xong, app gửi trong 5 giây: `{ "event": "auth", "data": { "token": "..." } }`. Token không để trên URL.
2. Máy chủ trả `ready` (`heartbeatSeconds`). App **tải lại danh sách booking sau mỗi lần nhận `ready`**, vì tin gửi lúc mất kết nối không được gửi lại.
3. Đơn tới: `booking.held`, `booking.confirmed`, `booking.cancelled`, `booking.expired`, `booking.acknowledged` (đã có người nhận, tắt chuông), `booking.checked_in`, `booking.checked_out`, `booking.room_moved` (đổi phòng), với `eventId`, `bookingId`, `createdAt`, `ageSeconds`. Trùng `eventId` thì bỏ qua. `ageSeconds` lớn thì chỉ cập nhật màn hình, không reo. Thao tác của chính quầy cũng có tin.
   - `alert.daily_limit_reached` (`data` rỗng, không `eventId`): khách sạn vừa hết hạn mức tin nhắn dự phòng trong ngày. App tải lại; trạng thái thật đọc ở `GET /hotel/alert-settings`.
4. Cứ 25 giây có `heartbeat`. Quá 2 nhịp không thấy thì app tự nối lại.
5. Mã đóng: `4401` phải đăng nhập lại, `4403` không có quyền hoặc chưa đổi mật khẩu tạm. Mã khác thì tự nối lại.
- Danh sách máy đang nối nằm trong bộ nhớ: backend chỉ được chạy **một tiến trình**. Muốn chạy nhiều thì phải phát tin qua Redis hoặc `LISTEN/NOTIFY` trước.

**Báo lại sau 60 giây (đã có khung, mặc định tắt):** `backend/src/notification/escalation.worker.ts` và module `backend/src/alert/` lập và gửi tin nhắn cho đơn chưa được nhận sau 60 giây. `ALERT_PROVIDER=none` (mặc định) thì worker không chạy; mới có nhà cung cấp giả `fake` cho dev/test.
- `GET/POST /alert-contacts`, `DELETE /alert-contacts/:id` (chủ hoặc quản lý): số nhận tin của khách sạn, lưu mã hoá, không API nào trả số đầy đủ, chỉ hiện 3 số cuối. Số lưu ở bảng `alert_contacts`.
- Bảng `hotel_alert_settings`: bật báo lại riêng từng khách sạn (`enabled_at`, mặc định tắt) và hạn mức tin mỗi ngày (`daily_limit`). API (`backend/src/alert/alert-settings.*`, tự chọn khi làm, chưa có trong bảng chốt mục 11):
  - `GET /hotel/alert-settings` (chủ, quản lý, lễ tân) → `{ enabled, enabledAt, dailyLimit, defaultDailyLimit, effectiveDailyLimit, usedToday, limitReached, providerConfigured }`. `dailyLimit` `null` là theo `ALERT_DAILY_LIMIT` của máy chủ (`defaultDailyLimit`). `usedToday` đếm như worker (tin đang gửi, đã nhận, chưa rõ; ngày theo múi giờ khách sạn). `limitReached` = đang bật và `usedToday >= effectiveDailyLimit`. `providerConfigured` false khi máy chủ `ALERT_PROVIDER=none`.
  - `PATCH /hotel/alert-settings` (chủ, quản lý) `{ enabled?, dailyLimit? }`, gửi ít nhất một trường; `dailyLimit` 0–1000 như CHECK của database, hoặc `null` để về theo máy chủ. Bật đặt `enabled_at = now()` (giờ máy chủ database), bật lại khi đang bật thì giữ mốc cũ, nên không nhắn muộn cho đơn cũ; tắt đặt `NULL`. Ghi nhật ký `hotel.alert_settings_updated` kèm giá trị cũ và mới của trường đổi (không đổi thì không ghi). Không nhận `enabledAt` từ app.
- **Số đo nhận đơn** (`backend/src/alert/ack-stats.*`, mục 6 thiết kế nhận đơn): `GET /hotel/ack-stats?days=7` (chủ, quản lý; `days` 1–30, mặc định 7, tính cả hôm nay) → `{ timezone, daily: [{ day, orders, acknowledgedInTime, acknowledgedLate, notAcknowledged, messages }], totals }`. Ngày theo múi giờ khách sạn. Đơn tính vào ngày bắt đầu chờ; `orders` chỉ gồm đơn đã nhận hoặc đã quá 60 giây (đơn còn trong 60 giây đầu chưa tính). Nhận trong 60 giây là `acknowledged_at <= escalate_at`. Đơn huỷ/hết hạn **không tính** vào số đo 60 giây (`orders`, `acknowledgedInTime`, `acknowledgedLate`, `notAcknowledged`; chủ dự án chốt 22/12/2026, kể cả đã nhận trước khi huỷ), nhưng tin nhắn đã gửi cho đơn đó vẫn đếm ở `messages`; bản ghi nhận đơn (`booking_acks`: mã đơn, nhân viên nhận, thời gian) vẫn giữ để đánh giá KPI lễ tân theo tháng, xem ở "Đơn nhận trễ theo lễ tân" bên dưới. `messages` đếm như hạn mức (đang gửi, đã nhận, chưa rõ) theo ngày gọi nhà cung cấp. Chỉ đọc, không ghi nhật ký. App Lễ tân hiện ở màn Cài đặt, phần "Nhận đơn 7 ngày qua" (chỉ chủ, quản lý thấy; chọn được 7, 14 hoặc 30 ngày).
- **Đơn nhận trễ theo lễ tân** (`backend/src/alert/late-acks.ts`, câu 53): `GET /hotel/ack-stats/late?month=YYYY-MM` (chủ, quản lý) → `{ month, timezone, staff: [{ staffCode, acknowledged, late, lateOrders: [{ bookingCode, waitingSince, acknowledgedAt, waitedSeconds }] }] }`. Chỉ mã đơn, mã nhân viên và thời gian (giờ khách sạn). Cùng cách đếm với số đo nhận đơn: tháng tính theo lúc đơn bắt đầu chờ, đơn huỷ/hết hạn không tính, đơn chưa ai nhận không tính cho ai. App Lễ tân: Cài đặt > Nhận đơn > "Đơn nhận trễ theo lễ tân".
- **Hết hạn mức thì báo quầy:** worker bỏ tin vì `daily_limit` thì gửi `alert.daily_limit_reached` (không `eventId`, không qua outbox, mất cũng không sao) tới kênh `/front-desk` của khách sạn đó. App Lễ tân tải lại, hỏi `GET /hotel/alert-settings` mỗi lần tải lại (kể cả sau `ready` và tải định kỳ), `limitReached` thì hiện dòng "Tin nhắn dự phòng đang tắt: đã hết hạn mức tin hôm nay. Chuông vẫn reo". Sang ngày mới hoặc nâng hạn mức thì dòng tự tắt ở lần tải sau.
- App Lễ tân: màn "Cài đặt khách sạn" (`apps/partner_app/lib/ui/hotel_settings_screen.dart`) có phần thêm và xoá số nhận tin, và phần "Báo lại bằng tin nhắn" (chủ, quản lý): công tắc bật/tắt (bật phải xác nhận vì tốn tiền), số tin đã dùng hôm nay, ô hạn mức (để trống là theo máy chủ), báo khi đã hết hạn mức hoặc máy chủ chưa nối nhà cung cấp. Phần "Khu vực" (chỉ chủ): chọn khu vực rồi lưu, hoặc gỡ (hỏi lại vì khách sạn biến khỏi app Khách).

**Sửa lượt ở đã chốt** (làm 15/12/2026, quyền `editClosedBookings`: chủ, quản lý, lễ tân):
- `POST /booking-rooms/:id/amend` `{ reason, startsAt?, endsAt? }`: bắt buộc `reason` (1–500 ký tự, cắt khoảng trắng), gửi ít nhất một giờ, kèm múi giờ. Chỉ cho lượt `checked_in`, `checked_out`, `no_show`; lượt `reserved` trả `409` (dùng xếp phòng, nhận phòng, gia hạn).
- Chỉ sửa giờ vào/ra dự kiến. Cùng transaction và thứ tự khoá như thao tác tại quầy; trigger tính lại khoảng chiếm phòng và tồn theo hạng, trùng phòng hoặc hết hạng trả `409`, không đổi gì. Lượt đang ở (`checked_in`) mà đổi giờ ra thì giờ ra mới phải sau bây giờ (như gia hạn), nếu không trả `400`, để phòng không bị nhả khi khách còn ở.
- Ghi `booking.amended` kèm lý do, trạng thái, giờ cũ và mới; gửi lại đúng giờ đang có thì không ghi. Lý do là chữ tự do: lễ tân không ghi tên, số điện thoại khách vào đây.
- Sửa tiền không nằm ở đây: sửa giá và khoản thu dùng API ở mục "Ghi giá và khoản thu tại quầy" (mục 3). Chỉ khi sửa bớt hoặc hoàn bằng chuyển khoản trên khoản đã duyệt thì đơn về "Chờ duyệt lại" để admin duyệt lại (câu 10, đã chốt 15/12/2026); sửa giá hay sửa bằng tiền mặt thì không, như đã ghi ở mục "Ghi giá và khoản thu tại quầy".
- **Chưa làm, tài liệu chưa nói:** sửa phòng của lượt đã nhận (database chặn, chuyển phòng là mở lượt mới), sửa giờ nhận/trả thực tế, đổi trạng thái đã chốt (vd. no-show về chờ), sửa booking đã huỷ.

**Khách đã ở xong** (câu 98: A, chủ dự án chốt 25/12/2026; quyền `completeMissedStays`: chủ, quản lý):
- Cho lượt `reserved` của đơn đã xác nhận mà giờ ra đã qua: quầy quên bấm nhận phòng, hoặc đơn kênh nhập bù chưa chốt. Trước đây chỉ huỷ hoặc "không đến" được, nên công nợ kênh bị thiếu. Lượt đã chốt không đến, đơn đã huỷ thì không dùng được.
- `POST /booking-rooms/:id/stayed` `{ roomId, reason, confirmEndedPeriod? }`: chọn phòng khách đã ở (được khác hạng), bắt buộc lý do (như sửa lượt đã chốt). Không gửi giờ: giờ nhận = giờ vào hẹn, giờ trả = giờ ra hẹn. Nhờ vậy đơn vào **kỳ đối soát của giờ ra hẹn** (không phải ngày bấm), báo cáo theo kênh, đối soát G2J, báo cáo ngày (lượt vào, lượt ra) cũng tính theo hai giờ đó. Kỳ đã qua thì `409` `settlement_period_ended`, gửi lại kèm xác nhận; kỳ đã khoá thì `409` `settlement_period_locked` (trigger cũng chặn).
- Một lệnh `reserved -> checked_out` (trigger `booking_rooms_guard` chỉ cho đường này khi giờ ra đã qua và giờ nhận/trả đúng bằng giờ hẹn; migration `1798040000000`). Trùng phòng, hết hạng trả `409` như các thao tác khác; máy chủ chặn thêm phòng có khách khác thật sự ở trong giờ đó (kể cả khách ra muộn hơn giờ hẹn, hoặc còn đang ở). Phòng đang có khách vào sau giờ ra và sau phút dọn của đơn vẫn chọn được; khách sau vào trong phút dọn thì phải chọn phòng khác. Chuyển khoản ghi sau khi chốt được coi là thu sau khi nhận phòng nên không qua hàng chờ Chủ duyệt. Phòng đã ngừng bán thì không chọn được.
- Ghi `booking.stay_completed` kèm lý do, phòng cũ, phòng mới, giờ; gửi lại cùng phòng thì không ghi thêm. Trigger ghi outbox `booking.checked_out` để các quầy tải lại; không có `booking.checked_in`, không gửi thông báo cho khách.
- Không đụng tiền: giá, khoản thu, cọc giữ nguyên; tiền chưa ghi thì ghi ở "Giá và khoản thu" (kỳ đã qua cũng hỏi xác nhận). Đơn còn chờ "Nhận đơn" thì dòng chờ được đóng, không ghi ai là người nhận: số đo 60 giây và đơn nhận trễ theo lễ tân vẫn tính là chưa ai nhận, như trước khi bấm.
- Khai lưu trú: lượt này thành khách đã trả phòng, nên hiện ở danh sách thiếu khai của khách cũ; nhập, khai hồ sơ cần quyền xem khách cũ (chủ, quản lý), như khách cũ khác.
- App Đối tác: nút "Khách đã ở xong" trong chi tiết đơn, ở lượt đủ điều kiện, chỉ chủ và quản lý thấy; hộp chọn phòng (chỉ phòng trống trong giờ của đơn theo dữ liệu đã tải, phòng đã xếp được chọn sẵn) và ô lý do.

**Dọn phòng sau khi khách trả** (câu 101: A và 103: A, chủ dự án chốt 25/12/2026; migration `1798050000000`):
- **Phút dọn tính từ lúc bấm trả thật** khi khách trả muộn hơn giờ hẹn. Hẹn ra 10:00, dọn 30 phút, khách trả 12:00: phòng bận tới 12:30 (trước đây bán lại được ngay 12:00). Trả sớm: như trước, phút dọn đã tính từ lúc trả thật. "Khách đã ở xong" (câu 98) có giờ trả = giờ ra hẹn nên không đổi.
- Trả phòng không bao giờ hỏng vì phút dọn: máy chủ thử giữ phút dọn sau lúc trả (cờ `booking_rooms.clean_after_checkout`, trong SAVEPOINT); vướng lượt kế tiếp đã xếp vào phòng (ràng buộc chống trùng) hoặc hạng đã kín ở giờ dọn (tính cả khách quá giờ) thì trả phòng như trước (phút dọn từ giờ ra hẹn). Khi đó `cleaningRush: true` nếu có người thật cần phòng trong phút dọn; chỉ vướng lượt cũ đã qua giờ mà quầy chưa chốt thì `false` (xem "Lượt cũ quầy chưa chốt" bên dưới). `true` thì app hiện "Phòng ... cần dọn gấp" và ô phòng ghi "Dọn gấp" (viền đỏ, bộ lọc không giấu). Cờ chỉ bật được đúng lúc trả phòng, không bật hay tắt sau đó (trigger chặn).
- Giờ trả (`checked_out_at`, kỳ đối soát, báo cáo ngày) luôn là lúc bấm thật; phút dọn chỉ đổi khoảng chiếm phòng và tồn phòng. Code không ghi outbox: trả phòng vẫn chỉ có `booking.checked_out` của trigger.
- **Dọn 0 phút** (mặc định): trả muộn **như trước câu 103**: không bật cờ, phòng trống lại từ giờ ra hẹn, không bao giờ báo dọn gấp lúc trả (không có phút dọn nào để thiếu). Nhắc "Chưa dọn" vẫn có. Phòng chưa dọn mà khách kế tiếp đã tới giờ vào (đang chờ) thì app vẫn ghi "Dọn gấp", kể cả dọn 0 phút: đó là tình trạng phòng thật (khách đứng chờ, phòng chưa dọn), không phụ thuộc phút dọn đã giữ (**tự chọn**).
- Hệ quả (dọn hơn 0 phút): tồn phòng tính theo block 30 phút, nên khách trả muộn rồi thì hạng vẫn tính phòng đó bận tới **hết block 30 phút chứa (lúc trả + phút dọn)**, kể cả block đang chạy. Chuyển phòng hay ngừng phòng ngay sau đó có thể bị chặn vì hạng đầy trong khoảng đó. Hẹn ra 10:00, dọn 15 phút, trả 12:10: hạng bận phòng đó tới 12:30.
- Gửi lại lệnh trả (bấm hai lần, mạng chập): trả đúng trạng thái đang có, `cleaningRush` chỉ `true` khi lượt đó còn là nhắc "Chưa dọn" của phòng, phút dọn sau lúc trả không giữ đủ và lúc gửi lại vẫn có người thật cần phòng trong phút dọn đó. Lượt từ trước migration, phòng đã bấm "Đã dọn xong" hay đã có lượt trả sau: `false`.
- **Lượt cũ quầy chưa chốt không làm báo "Dọn gấp"** (25/12/2026): lượt `reserved` đã qua hết giờ hẹn mà chưa chốt không đến (hoặc huỷ) thì không ai tới nữa, nên khách trước trả muộn không báo "Dọn gấp" vì lượt đó. "Dọn gấp" cần cả hai: phút dọn sau lúc trả không giữ đủ, và có người thật cần phòng trong phút dọn đó (lượt đang chờ hoặc đang ở chính phòng này, hoặc hạng kín, tính cả khách quá giờ đã nhận phòng trước khi hết phút dọn). Chốt lượt cũ ở phòng này bằng "Khách đã ở xong" cũng không làm báo lại. Tính theo lúc xem: khách kế tiếp huỷ hoặc hết giờ mà không tới thì thôi báo; phòng mất phút dọn mà có khách mới xếp vào ngay thì lúc đó báo. "Chưa dọn" vẫn hiện như thường.
- **Chưa sửa (lỗi nhỏ, ghi lại):** trong tình huống trên phòng vẫn **mất phút dọn sau lúc trả** (bán lại được ngay): khoảng chiếm kéo dài vướng lượt cũ, ràng buộc chống trùng không biết lượt đó đã "chết". Sửa đúng phải đổi lượt cũ (tự chốt không đến) hoặc nới ràng buộc chống trùng, cả hai đều là quyết định nghiệp vụ, nên để nguyên. Quầy chốt không đến đúng lúc thì không gặp.
- **"Chưa dọn"**: trả phòng hoặc chuyển phòng (lượt `checked_in -> checked_out`) thì trigger ghi bảng `room_cleaning` (mỗi phòng một dòng, lượt trả gần nhất). Phòng hiện "Chưa dọn" tới khi lễ tân bấm **"Đã dọn xong"**, kể cả đã hết phút dọn (trước đây tự thành trống). **Chỉ để nhắc**: không đụng tồn phòng hay chống trùng, phòng chưa dọn vẫn bán, xếp, nhận khách được (sơ đồ phòng tính là trống khi đã hết phút dọn). Có khách mới vào phòng thì thôi nhắc. "Khách đã ở xong" không tạo nhắc. Dữ liệu trước migration không có nhắc.
- `POST /rooms/:id/cleaned` `{ bookingRoomId }` (lượt trả đang thấy trên màn hình), quyền `markRoomsCleaned` (chủ, quản lý, lễ tân; **tự chọn**, như nhận, trả phòng), đọc lại quyền trong transaction. Bấm lại hoặc hai máy cùng bấm: một lần ghi `room.cleaned` (kèm lượt, giờ trả, dọn gấp), các lần sau trả `200` như đã có. Màn hình cũ (phòng đã có lượt trả sau) hoặc không có gì chờ dọn: `409`. Phòng khách sạn khác: `404`. Báo các quầy khác qua kênh WebSocket (`rooms.changed`, không qua outbox; mất tin thì quầy tải lại theo nhịp 20 giây).
- Bấm "Đã dọn xong" sớm **không** nhả phút dọn còn lại (vẫn không bán được tới hết phút dọn): ô phòng ghi "Giữ giờ dọn". Muốn nhả sớm thì phải hỏi chủ dự án.
- `GET /rooms` trả thêm `cleaning: { bookingRoomId, vacatedAt, rush } | null`. App Đối tác: ô phòng "Chưa dọn" (giữ bao lâu hoặc giờ trả) có nút "Đã dọn xong"; phòng có khách kế tiếp đang chờ mà chưa dọn thì ghi thêm "Chưa dọn" và "Dọn gấp"; sơ đồ giờ ghi "Chưa dọn"/"Dọn gấp" dưới mã phòng, chạm để báo đã dọn xong.

**Chưa có:** nhà cung cấp tin nhắn thật (SMS/Zalo) cho báo lại sau 60 giây.

## 9. Thứ tự làm (chủ dự án chốt 14/12/2026: quản trị khách sạn trước, app Khách sau)
Lý do: chủ khách sạn coi phần quản trị (nhập một lần, dùng cho tồn phòng, lưu trú, hoá đơn, đối soát) là thứ dùng được ngay và bán được, còn nghi ngờ lợi ích của app đặt phòng riêng (hoa hồng G2J chỉ khoảng 10–15 triệu/tháng).

1. Phòng, booking, sơ đồ phòng, check-in/check-out, tài khoản từng nhân viên. **Đã có** (mục 8, mục 11); sửa booking đã chốt mới có phần sửa giờ.
2. Thanh toán và duyệt chuyển khoản.
3. Khai lưu trú và hoá đơn.
4. Đối soát kênh, chi phí, báo cáo.
5. Kéo booking từ kênh về qua email (mục 2), rồi mới tới kết nối trực tiếp với EZCloud, G2J. **Thiết kế: `docs/thiet-ke-nhan-don-email.md`** (chủ dự án chốt 19/12/2026: hộp Gmail riêng, giữ phòng ngay rồi admin duyệt, G2J trước). Chia 5 PR:
   - [x] 5.1 Bộ tách email đơn mới G2J và ezCloud kèm test mẫu (26/12, `backend/src/intake/parsers/`), chưa nối vào luồng đọc thư. Cột `inbound_emails` cho đơn thêm ở 5.3. Thư huỷ, đổi giờ: chờ mẫu.
   - [ ] 5.2 Đọc hộp thư IMAP, nhận diện khách sạn, chống email giả (Opus). Đã có đọc thư và API "Cần xem tay"; còn chống email giả (chờ mẫu `.eml`, câu 18).
   - [ ] 5.3 Tạo đơn từ email, báo khẩn khi hết phòng (Opus, `booking-core`).
   - [ ] 5.4 App Lễ tân: màn "Đơn kênh chờ duyệt" và "Cần xem tay", quyền `approveChannelBookings` (Sonnet, review Opus). Đã có "Cần xem tay" (`apps/partner_app/lib/ui/inbound_emails_screen.dart`); còn "Đơn kênh chờ duyệt".
   - [x] 5.5 Web quản trị: khai người gửi và map hạng phòng theo kênh (Sonnet): `channel_senders_screen.dart`, `channel_room_map_screen.dart`. Máy chủ chưa dùng danh sách người gửi để lọc thư.
   - [ ] 5.6 Đợt 2: ezCloud (Agoda, Trip…), chống trùng khi một đơn về 2 email.
6. App Khách và đặt phòng trực tiếp: giữ ở mức đã làm (mục 8), làm tiếp sau các bước trên. Lễ tân AI để sau cùng.

Thứ tự giữa bước 2–5 là đề xuất, chưa chốt.

**Chốt 19/12/2026 (sau khi so với RevPilot), ba việc đi trước danh sách trên:**
- [x] Khoá tạm phòng và số phòng mở bán theo mốc (Opus). Làm 19/12/2026, xem mục 8 "Khoá phòng và số phòng mở bán".
- [x] Sơ đồ phòng theo giờ: không kéo thả, không sửa giờ trên sơ đồ. Ngày đã qua chạm một lượt thì mở chi tiết đơn (kể cả đơn đã ra quá 24 giờ, đã rời danh sách) để ghi thu hoặc sửa theo quyền như bình thường.
- [x] Tài liệu đào tạo lễ tân.

Các ý tưởng khác (giá phút chót…) nằm ở `docs/y-tuong-san-pham.md`, **chưa chốt, chưa vào thứ tự làm**.

## 10. Cần chủ dự án trả lời
1. EZCloud: 8% và 800.000đ là phí gì, tính theo kỳ nào?
2. ~~Cần bao nhiêu phút dọn giữa hai khách cùng phòng?~~ Chốt 14/12/2026: khách sạn tự cấu hình.
3. ~~Bảng giá chuẩn theo hạng, số giờ, cuối tuần, lễ và phụ thu quá giờ?~~ Chốt 14/12/2026: khách sạn tự cài đặt, số liệu mẫu cứ giả định. Khung giả định: giá theo hạng phòng, gồm theo giờ (gói giờ đầu + mỗi giờ thêm), qua đêm, theo ngày, phụ thu quá giờ; cuối tuần và lễ là bảng giá riêng đè lên giá thường.
4. ~~Bán giờ có được lấn vào phòng đang chừa cho đêm không? Chừa mấy phòng?~~ Chốt 14/12/2026: không chừa phòng đêm.
5. `KYNP` là nguồn gì?
6. Sheet `CHI` đang nằm ở đâu?
7. Quy tắc xuất hoá đơn cho khách đặt trực tiếp (kế toán xác nhận)?
8. ~~Ai được duyệt tiền, sửa booking đã chốt và xem giấy tờ khách?~~ Đã chốt 14/12/2026, xem mục 11.
9. ~~G2J và EZCloud báo booking qua email hay chỉ qua app đối tác? EZCloud có gửi email hoặc cho xuất file booking không?~~ Trả lời 14/12/2026: cả G2J và ezCloud đều gửi email đơn mới (đã có mẫu). ezCloud có API/webhook không thì chưa biết.
10. ~~Chủ khách sạn nói chỉ mình anh ấy duyệt chuyển khoản, và booking đã chốt bị sửa số tiền thì hiện lại để anh ấy duyệt. Bảng mục 11 đang cho cả quản lý và kế toán duyệt. Giữ bảng chung hay cho từng khách sạn tự chỉnh?~~ Chốt 15/12/2026: **admin** duyệt. Admin là vai trò Chủ, xem mục 11 (chốt 15/12/2026, theo khuyến nghị).
11. Phần khách sạn tự giảm ghi vào đâu khi quyết toán? Số "tiền về khách sạn" (190k trong ví dụ mục 12) lấy từ đâu: email booking hay bảng đối soát của G2J?
12. Email G2J có tách được "giá gạch ảo", "G2J giảm" và "khách sạn giảm" không, hay gộp chung một dòng giảm giá?
13. Tiền ở thêm thu tại quầy của booking G2J có bị tính hoa hồng 16,2% không? (App đang tính là **không**, chờ Richard xác nhận)
14. Booking trả trước thông thường (không thuộc loại không hoàn tiền) mà khách không đến: có tính công nợ không? Huỷ sau hạn miễn phí thì thu bao nhiêu? (App đang để `needs_review`)
15. Hoa hồng và chính sách huỷ cụ thể của Agoda, Trip, Traveloka? Mẫu email huỷ, đổi giờ, "trả tại khách sạn" của từng kênh?
16. ~~App mới thay Google Sheet, PMS (thẻ phòng) hay ezCloud, hay chạy song song với cái nào?~~ Chốt 24/12/2026: giai đoạn đầu chạy song song, sau thay Google Sheet; vẫn dựa một phần vào ezCloud (nhận đơn từ kênh; việc quầy như thẻ phòng, phiếu thu, hoá đơn). Giảm phòng trống trên kênh khi app bán phòng: app tự đẩy, lễ tân hoặc ezCloud đều được, hướng phát triển là app và lễ tân (đã có nhắc đóng kênh; tự đẩy chưa làm, chưa biết kênh nào cho kết nối).
17. ~~Khách không đến: lễ tân được chốt no-show từ giờ hẹn (như app đang làm) hay phải chờ qua giờ ra? Mục 12 nói khách được đến bất cứ lúc nào trong khung đã đặt.~~ Chốt 24/12/2026: chốt từ giờ hẹn, như app đang làm.
18. Nhận đơn qua email (thiết kế mục 10): gửi 2–3 email G2J dạng `.eml` (đơn mới, huỷ, đổi giờ; đã thay tên và số điện thoại khách) và địa chỉ người gửi của G2J.
19. Hộp thư của khách sạn Richard là Gmail hay loại khác (để hướng dẫn đặt chuyển tiếp)?
20. ~~Giữ thư gốc của email đơn bao nhiêu ngày (đề xuất 30)?~~ Chốt 24/12/2026: 30 ngày.
21. ~~Đơn từ email chưa được admin duyệt có cho check-in không (đề xuất: có)? Kênh bán vượt (hết phòng) thì báo khẩn cho lễ tân và chủ đã đủ chưa?~~ Chốt 24/12/2026: cho check-in; báo lễ tân và chủ là đủ.

## 11. Phân quyền nhân viên (chủ dự án chốt 14/12/2026)

| Quyền | Chủ | Quản lý | Lễ tân | Kế toán |
|---|---|---|---|---|
| Duyệt tiền chuyển khoản (chốt 15/12/2026: chỉ Chủ) | ✓ | | | |
| Sửa booking đã chốt (phải ghi lý do, có nhật ký) | ✓ | ✓ | ✓ | |
| "Khách đã ở xong" cho lượt quá giờ ra mà quên nhận phòng, phải ghi lý do (`completeMissedStays`; câu 98, chủ dự án chốt 25/12/2026) | ✓ | ✓ | | |
| Xem giấy tờ khách đang ở | ✓ | ✓ | ✓ | |
| Xem giấy tờ khách cũ | ✓ | ✓ | | |
| Quản lý tài khoản lễ tân | ✓ | ✓ | | |
| Quản lý tài khoản vai trò khác | ✓ | | | |
| Xem nhật ký thao tác | ✓ | | | |
| Duyệt tay booking từ kênh (`approveChannelBookings`; Chủ, hoặc người được Chủ cấp `approve_channel_bookings`) | ✓ | | | |
| Đọc thư gốc của kênh trong "Cần xem tay" (`viewRawEmails`; không cấp riêng được, mỗi lần xem có nhật ký) | ✓ | | | |
| Xem đối soát kênh, chỉ đọc (`viewSettlements`; chủ dự án chốt 22/12/2026) | ✓ | ✓ | | ✓ |
| Khoá kỳ đối soát (`lockSettlements`; câu 68, theo khuyến nghị, chủ dự án chưa trả lời) | ✓ | | | ✓ |
| Mở khoá kỳ đối soát, phải ghi lý do (`unlockSettlements`; theo code, chưa hỏi chủ dự án) | ✓ | | | |
| Khai lưu trú, xem ai còn thiếu và đánh dấu đã khai (`declareStayGuests`; chủ dự án chốt 22/12/2026) | ✓ | ✓ | ✓ | |
| Tra khách cũ theo giấy tờ, điện thoại, biệt danh (`lookupPastGuests`; chủ dự án chốt 22/12/2026) | ✓ | ✓ | | |
| Khoá phòng và số phòng mở bán, cả xem lẫn sửa (`manageRoomSales`; chủ dự án chốt 19/12/2026) | ✓ | ✓ | ✓ | |
| Sửa bảng giá theo hạng phòng (`manageRoomRates`; theo code, chưa hỏi chủ dự án) | ✓ | ✓ | | |
| Thêm hạng phòng và phòng (`manageRooms`; theo code, chưa hỏi chủ dự án) | ✓ | ✓ | | |
| Đặt ngưỡng đóng kênh (`manageChannelThresholds`; mọi nhân viên xem) | ✓ | ✓ | | |
| Ghi giá và khoản thu tại quầy (`recordPayments`; theo code, chưa hỏi chủ dự án) | ✓ | ✓ | ✓ | |
| Kết ca, ghi và huỷ khoản chi từ két (`closeCashShifts`; câu 102, tự chọn theo người ghi thu) | ✓ | ✓ | ✓ | |
| Xem lại phiếu kết ca (`viewCashShifts`; câu 102: Chủ, Quản lý) | ✓ | ✓ | | |
| Xem giá thật và khoản đã thu (`viewPayments`; theo code, chưa hỏi chủ dự án) | ✓ | ✓ | ✓ | ✓ |
| Sửa giá booking đã huỷ hoặc đã có khoản thu (`editLockedPrice`; theo code, chưa hỏi chủ dự án) | ✓ | ✓ | | |
| Đánh dấu, bỏ đánh dấu đơn không hoàn tiền (`markNonRefundable`; chủ dự án chốt 22/12/2026) | ✓ | ✓ | ✓ | |
| Chọn kênh được áp dụng không hoàn tiền (`manageNonRefundableChannels`; chủ dự án chốt 22/12/2026) | ✓ | | | |

- Chốt 15/12/2026: việc **duyệt tay booking từ kênh** (mục 2) và **duyệt chuyển khoản** (mục 3, câu 10) do **admin** làm, và cần có phân quyền. 
- **Admin = Chủ khách sạn** (chốt 15/12/2026, theo khuyến nghị). Chủ được cấp quyền duyệt cho người khác trong màn phân quyền (đã làm khung quyền 16/12/2026, xem "Quyền duyệt cấp riêng" dưới). Chữ "admin" ở đây là vai trò "Chủ" trong bảng trên, và dòng "admin duyệt" của câu hỏi 10 nay được hiểu là Chủ.
- Hàng "Duyệt tiền chuyển khoản" đã sửa theo chốt 15/12/2026: chỉ Chủ (bảng 14/12/2026 cho cả Quản lý và Kế toán). `StaffPolicy.approvePayments` cho `owner` và người được Chủ cấp riêng.
- Mỗi nhân viên thuộc một khách sạn và có một vai trò. Đăng nhập bằng mã khách sạn + mã nhân viên + mật khẩu (tối thiểu 8 ký tự).
- Phiên dài 12 giờ. App Đối tác nhắc từ 30 phút trước hạn; phiên tự hết giữa ca thì reo lặp ở màn đăng nhập tới khi có người chạm (câu 97, tự chọn). Sai mật khẩu 5 lần trong 15 phút từ một địa chỉ mạng thì địa chỉ đó bị tạm khoá 15 phút với tài khoản đó; nơi khác vẫn đăng nhập được (câu 76, tự chọn theo khuyến nghị 23/12/2026). Cộng mọi địa chỉ tới 30 lượt trong 15 phút thì khoá cả tài khoản 15 phút. Đặt lại mật khẩu thì gỡ hết. IPv6 gộp theo /64; bảng `staff_login_counters` chỉ lưu bản băm địa chỉ. **Máy chủ sau reverse proxy phải đặt `TRUST_PROXY`**, không thì mọi người chung một địa chỉ và khoá như trước. Không chặn được người dùng chung mạng với quầy (vd. wifi khách): nên tách wifi khách khỏi mạng quầy.
- Mật khẩu người khác cấp là tạm, phải đổi ở lần đăng nhập đầu. Đặt lại mật khẩu, khoá hoặc đổi vai trò thì đăng xuất mọi máy.
- Mọi lần xem giấy tờ khách đều ghi nhật ký. Nhật ký chỉ thêm.

**Đã làm:** `staff`, `staff_sessions`, `audit_log`, API đăng nhập và quản lý nhân viên (`backend/src/staff/`). Quyền duyệt tiền dùng ở `GET/POST /payment-reviews` (mục 3); xem giấy tờ khách dùng ở hồ sơ khai lưu trú (mục 5); sửa booking đã chốt dùng ở `POST /booking-rooms/:id/amend` (mục 8).
- **Quy tắc nhận khách** (`backend/src/hotel/`, tự chọn khi làm, chưa có trong bảng chốt): mọi nhân viên xem được `GET /hotel/booking-rules` → `{ maxHours, bookableDays, dayLastStartHour }`; chỉ chủ và quản lý sửa được `PATCH /hotel/booking-rules` (gửi một hoặc nhiều trường), ghi nhật ký `hotel.booking_rules_updated` kèm giá trị cũ và mới (không đổi gì thì không ghi).
  - Khoảng hợp lệ, theo cách app Khách hiểu (`stay_window.dart`): `dayLastStartHour` 14–35 (đếm từ 00:00 ngày đặt: 27 là 03:00, 35 là 11:00 sáng hôm sau, trước giờ trả phòng 12:00); `maxHours` 1–24; `bookableDays` 1–30, tính cả hôm nay; đơn qua đêm và theo ngày tính theo ngày của đêm đó (giờ vào sau nửa đêm, trước 12:00, thuộc đêm hôm trước). Cận trên 24 và 30 là trần kỹ thuật, chủ dự án chưa chốt. Sai thì `400`.
  - Đơn đang giữ hoặc đã đặt không bị ảnh hưởng khi đổi quy tắc; app gửi lại đúng chỗ đang giữ vẫn nhận lại chỗ đó. Chỉ khung giờ tìm và giữ chỗ mới xét theo quy tắc mới.
- **Ẩn danh thông tin khách** (`backend/src/privacy/`, theo mẫu quy tắc nhận khách, chưa có trong bảng chốt): mọi nhân viên xem `GET /hotel/guest-privacy` → `{ anonymous, guestAppAnonymous }`; chủ và quản lý đổi `PATCH /hotel/guest-privacy` `{ anonymous }`, ghi nhật ký `hotel.guest_anonymous_updated` kèm giá trị cũ và mới (không đổi thì không ghi). Nút của app Khách chỉ quản trị toàn hệ thống đổi: `GET/PATCH /platform/guest-privacy` `{ anonymous }`, ghi `guest_app.anonymous_updated` vào `platform_audit_log`. App Lễ tân có công tắc trong màn Cài đặt (tắt ẩn danh phải xác nhận).
- **Ngưỡng đóng kênh** (chủ dự án chốt 24/12/2026; `backend/src/hotel/channel-thresholds.*`, bảng `hotel_channel_thresholds`): mỗi kênh một số X (`GET/PUT /hotel/channel-thresholds`, trống là không nhắc). Hạng nào còn từ X phòng trở xuống ở một khối 30 phút trong 24 giờ tới thì app Lễ tân nhắc đóng kênh (`GET /hotel/channel-close-alerts`). App không tự đóng kênh, không đổi tồn phòng. Số còn lại tính như `GET /bookings/availability`; khoá tạm phòng và số mở bán không trừ vì chỉ chặn app Khách. Hạng có tổng số phòng không quá X thì luôn bị nhắc. Kênh `direct`, `walk_in`, kênh nhắn tin không áp dụng.
- **Phút dọn phòng** (`backend/src/hotel/cleaning.*`, theo mẫu quy tắc nhận khách, chưa có trong bảng chốt): mọi nhân viên xem `GET /hotel/cleaning` → `{ cleaningMinutes }`; chủ và quản lý sửa `PATCH /hotel/cleaning` `{ cleaningMinutes }`, ghi nhật ký `hotel.cleaning_minutes_updated` kèm giá trị cũ và mới (không đổi thì không ghi). Khoảng 0–1440 phút như CHECK của database; cận trên và bước nhảy chủ dự án chưa chốt. Sai thì `400`.
- **Bảng giá theo hạng phòng** (`backend/src/hotel/room-rates.*`, theo mẫu quy tắc nhận khách, chưa có trong bảng chốt): mọi nhân viên xem `GET /hotel/room-rates` → `[{ roomTypeId, code, name, rate }]` (mọi hạng của khách sạn mình; `rate` là `null` khi hạng chưa có giá); chủ và quản lý sửa `PUT /hotel/room-rates/:roomTypeId` gửi **đủ năm trường** `{ hourFirstHours, hourFirstVnd, hourExtraVnd, nightVnd, dayVnd }` (thêm mới hoặc thay cả dòng), ghi nhật ký `hotel.room_rate_updated` (đích là hạng phòng) kèm giá trị cũ và mới của trường đổi, lần đầu thì giá cũ là `null`; không đổi gì thì không ghi.
  - Khoảng hợp lệ: `hourFirstHours` 1–24 như CHECK của database; tiền là số nguyên VND 0–1.000.000.000. Cận trên tiền là trần kỹ thuật, chủ dự án chưa chốt mức tối đa hay bước làm tròn. Sai thì `400`; hạng của khách sạn khác hoặc không có thì `404`.
  - Giá là giá tham khảo app Khách hiện; giữ chỗ chụp số đã báo vào đơn (`bookings.quoted_price_vnd`), nên đổi giá không ảnh hưởng đơn đã có hay chỗ đang giữ.
  - Xoá giá (đưa hạng về "chưa có giá"): `DELETE /hotel/room-rates/:roomTypeId`, cùng quyền sửa (`manageRoomRates`: chủ, quản lý), trả hạng với `rate: null`. Ghi nhật ký `hotel.room_rate_deleted` (đích là hạng phòng) kèm giá cũ của đủ năm trường (`...From`, `...To` là `null`); hạng vốn chưa có giá thì trả `200`, không ghi. Hạng của khách sạn khác hoặc không có thì `404`. Không ảnh hưởng đơn đã có hay chỗ đang giữ (đã chụp giá).
- **Thêm hạng phòng và phòng** (`backend/src/hotel/room-setup.*`, chưa có trong bảng chốt; app Đối tác, màn "Hạng phòng và phòng": thêm hạng và phòng, sửa tên hạng, mô tả và tiện ích của hạng (xem mục API app Khách), chạm vào phòng để sửa mã, đổi hạng, ngừng hoặc bật lại trong một hộp thoại (bấm "Lưu", chỉ gửi trường đã đổi; chỉ Chủ, Quản lý)): `PATCH /hotel/room-types/:id` `{ name }` đổi tên, mã giữ nguyên, ghi nhật ký `room_type.updated` kèm tên cũ và mới, tên không đổi thì không ghi; `POST /hotel/room-types` `{ code, name }` → `{ id, code, name, sortOrder }` (xếp cuối); `POST /hotel/rooms` `{ roomTypeId, code }` → `{ id, roomTypeId, code, isActive }`, mỗi lần một phòng. Mã tự viết hoa, không trùng trong khách sạn (kể cả phòng đang ngừng), trùng thì `409` (`room_type_code_taken`, `room_code_taken`). Ghi nhật ký `room_type.created`, `room.created`. Phòng mới bán được ngay ở mọi kênh, tồn phòng do trigger cộng; khoảng đã nhập số mở bán thì app Khách vẫn theo số đó.
  - Ngừng/bật lại phòng: `PATCH /hotel/rooms/:roomId` `{ isActive }`, cùng quyền `manageRooms`, trả `{ id, roomTypeId, code, isActive }`; ghi `room.deactivated` / `room.activated`, không đổi thì không ghi; phòng của khách sạn khác `404`.
  - Không ngừng được (`409`): `room_in_use` khi phòng đang có khách hoặc đã xếp cho lượt chưa kết thúc (kể cả đơn quá giờ mà quầy chưa chốt không đến), quầy chuyển phòng trước; `room_needed_for_bookings` khi các phòng còn lại của hạng không đủ cho đơn và chỗ đang giữ (kể cả chưa xếp phòng) ở block hiện tại hoặc tương lai. Có tính khách quá giờ; phòng đang dọn thì ngừng được, chỉ tính là bận tới hết phút dọn của nó; chỗ giữ hết hạn được nhả trước khi xét. Phòng trống vừa ngừng thì thôi bán ngay từ block đang chạy (migration `tong-phong-khi-ngung`).
  - Sửa mã, đổi hạng phòng (làm 24/12/2026, tự chọn bên chặt, chưa hỏi chủ dự án): cùng `PATCH /hotel/rooms/:roomId`, gửi một hoặc nhiều trường trong `{ isActive, code, roomTypeId }` (trống thì `400`), cùng quyền `manageRooms` (đọc lại quyền trong transaction). Mã tự viết hoa; trùng mã trong khách sạn (kể cả phòng đang ngừng) thì `409 room_code_taken`. Ghi `room.code_updated` `{ codeFrom, codeTo, roomTypeId }` và `room.type_changed` `{ code, roomTypeIdFrom, roomTypeIdTo, roomTypeCodeFrom, roomTypeCodeTo }`; trường không đổi thì không ghi. Hạng đích của khách sạn khác hoặc không có thì `404`.
  - **Chỉ đổi hạng được khi không còn lượt nào gắn với phòng** (mọi trạng thái, kể cả đã trả, đã huỷ), nếu không thì `409 room_has_stays`: nhập sai lúc dựng phòng thì sửa được trước khi bán; phòng đã dùng thì ngừng phòng đó và thêm phòng mới ở hạng kia. Lý do: tồn phòng theo block ghi hạng của từng lượt, còn nhiều phép tính (khách quá giờ, số mở bán, danh sách đơn, sửa giờ lượt cũ) đọc hạng hiện tại của phòng. Đổi hạng phòng đang dọn thì hạng mới bán được chỗ của phòng đang dọn (bán vượt), và sửa giờ lượt cũ sau đó sẽ tính block mới vào hạng mới (lệch số liệu cũ). Database cũng chặn (trigger `rooms_check_type_change`, migration `1798010000000_doi-hang-phong`).
  - Đổi hạng cũng không được khi phòng đang khoá bán app (`409 room_locked`, mở khoá trước), vì số mở bán trừ khoá theo hạng; khi hạng cũ không còn đủ phòng cho đơn và chỗ đang giữ từ block đang chạy, kể cả khách quá giờ (`409 room_needed_for_bookings`, như ngừng phòng; chỗ giữ hết hạn được nhả trước). Tồn phòng hai hạng do trigger tính lại từ block đang chạy, block đã qua giữ nguyên. Phòng đang ngừng đổi hạng được, bật lại thì bán ở hạng mới.
  - Khoá phòng và số mở bán của app Khách không chặn việc ngừng và được giữ nguyên: bật lại thì phòng đang khoá vẫn khoá. App bán theo số nhỏ hơn giữa số mở bán và số phòng thật còn lại.
- **Báo lại bằng tin nhắn** (`backend/src/alert/alert-settings.*`, chưa có trong bảng chốt): xem `GET /hotel/alert-settings` cho chủ, quản lý, lễ tân (`viewAlertSettings`: quầy cần biết khi tin nhắn dự phòng hết hạn mức; kế toán không cần); sửa `PATCH /hotel/alert-settings` cho chủ, quản lý (`manageAlertSettings`, theo quyền số nhận tin vì tốn tiền), ghi `hotel.alert_settings_updated`. Chi tiết ở mục 8.
- **Khoá phòng và số phòng mở bán** (chủ dự án chốt 19/12/2026): `manageRoomSales` = chủ, quản lý, lễ tân (kế toán không), cả xem lẫn sửa. Chi tiết ở mục 8.
- **Số đo nhận đơn** (`backend/src/alert/ack-stats.*`, chưa có trong bảng chốt): `GET /hotel/ack-stats` cho chủ, quản lý (`viewAckStats`, tự chọn theo quyền sửa hạn mức tin; lễ tân, kế toán không xem). Chi tiết ở mục 8.
- `GET /audit-log` trả thêm `labels` (id → mã đơn, mã phòng, tên hạng, mã nhân viên, tên khu vực; không có thông tin khách); app dịch chi tiết ở `audit_details.dart`.
- Màn nhật ký thao tác trong app Đối tác (`apps/partner_app/lib/ui/audit_log_screen.dart`) hiện tên tiếng Việt cho `hotel.room_rate_updated` ("Sửa bảng giá phòng"), `hotel.alert_settings_updated` ("Sửa báo lại bằng tin nhắn"), `booking.amended` ("Sửa giờ đơn đã chốt"), `booking.non_refundable_updated` ("Đánh dấu đơn không hoàn tiền"), `room.code_updated` ("Sửa mã phòng"), `room.type_changed` ("Đổi hạng phòng"), `cash_shift.expense_recorded` ("Ghi khoản chi từ két"), `cash_shift.expense_voided` ("Huỷ khoản chi từ két") và `cash_shift.closed` ("Kết ca"); mã chưa có tên thì hiện nguyên mã.
- **Đánh dấu đơn không hoàn tiền** (chủ dự án chốt 22/12/2026): Chủ, Quản lý, Lễ tân (`markNonRefundable`), theo danh sách kênh Chủ bật (`manageNonRefundableChannels`, chỉ Chủ). Chi tiết ở mục 8.
- **Quyền duyệt cấp riêng** (`staff_permissions`, migration `1797630000000`, làm 16/12/2026): hai quyền `approve_payments` (duyệt chuyển khoản, mục 3) và `approve_channel_bookings` (duyệt tay booking từ kênh, mục 2). Chủ luôn có; **mặc định không ai khác có**. `StaffPolicy.approvePayments`/`approveChannelBookings` = Chủ hoặc người được cấp; `grantApprovals` (cấp/thu) chỉ Chủ.
  - API: `PUT /staff/:id/permissions/:permission` cấp, `DELETE` cùng đường dẫn thu; trả tài khoản kèm `permissions`. Gọi lại cùng giá trị thì không đổi, không ghi nhật ký. Ghi `staff.permission_granted`/`staff.permission_revoked` (`details.permission`). `GET /staff` và `GET /auth/me` trả thêm `permissions`.
  - Không cấp cho Chủ (`409`, database cũng chặn), cho chính mình (`403`), cho tài khoản đang khoá (`409`); khách sạn khác `404`. Quản lý gọi thì `403`.
  - **Chủ phải là người đặt mật khẩu tạm gần nhất** (câu 73, tự chọn theo khuyến nghị 23/12/2026; cột `staff.password_by_owner`): Quản lý tạo tài khoản hoặc đặt lại mật khẩu thì cấp quyền trả `409` `owner_password_reset_required`, kể cả khi nhân viên đã tự đổi mật khẩu. App hỏi rồi đặt lại, hiện mật khẩu tạm và cấp luôn. **Nâng vai trò** lên Quản lý, Kế toán hoặc Chủ cũng đòi như vậy (cùng mã lỗi), vì vai trò mới có quyền mà người biết mật khẩu cũ không có; hạ vai trò của Chủ và đổi về lễ tân thì không đòi. Ai đã được nâng trước bản này từ tài khoản lễ tân do Quản lý tạo thì Chủ nên đặt lại mật khẩu cho họ một lần. Tài khoản có trước migration coi như chưa do Chủ đặt; quyền đã cấp vẫn giữ (Quản lý từng tạo tài khoản đó thì Chủ nên thu, đặt lại mật khẩu rồi cấp lại). Chưa xử lý: Chủ đặt mật khẩu rồi bị hạ vai trò thì vẫn tính là do Chủ đặt.
  - Hiệu lực ngay: quyền đọc lại từ database ở mỗi request, nên thu quyền có hiệu lực từ request kế tiếp, không cần đăng xuất. **Đổi vai trò hoặc khoá tài khoản thì thu hết quyền duyệt** (tự chọn bên an toàn, chưa hỏi chủ dự án), ghi vào `staff.updated` (`details.permissionsRevoked`, các quyền nối bằng dấu phẩy); Chủ phải cấp lại. **Người không phải Chủ (Quản lý) đặt lại mật khẩu cũng thu hết quyền duyệt** của người đó, vì người đặt lại biết mật khẩu tạm (ghi `permissionsRevoked` vào `staff.password_reset`); Chủ đặt lại thì giữ quyền.
  - App Lễ tân: màn Nhân viên, Chủ thấy hai công tắc dưới mỗi nhân viên không phải Chủ. Bật phải xác nhận, tắt làm ngay; tài khoản khoá thì không bật được. Hộp xác nhận đổi vai trò/khoá báo trước quyền sẽ bị thu. Nhật ký hiện "Cấp quyền duyệt"/"Thu quyền duyệt".
  - `approvePayments` đã dùng ở `/payment-reviews` (duyệt chuyển khoản). Đã có route dùng `approveChannelBookings`: `GET /inbound-emails` và `POST /inbound-emails/:id/handled` (lát 2). Bảng kê booking từ kênh chờ duyệt chưa có. Khi làm, route khai `@Can(StaffPolicy, 'approveChannelBookings')`, và phải đọc lại quyền trong transaction (như `StaffService.lockActor`) để người vừa bị thu quyền không hoàn tất thao tác đang dở.
- **Ghi giá và khoản thu** (chưa có trong bảng chốt, tự chọn bên chặt, chưa hỏi chủ dự án): `recordPayments` = Chủ, Quản lý, Lễ tân (theo quyền vận hành booking); `viewPayments` thêm Kế toán (chỉ xem); `editLockedPrice` (sửa giá booking đã huỷ hoặc đã có khoản thu) = Chủ, Quản lý. Đổi trong `StaffPolicy`.
- Route mới mặc định bị chặn. Phải khai `@Can(StaffPolicy, '...')`, hoặc `@Public()` nếu thật sự mở cho người ngoài.
- Dữ liệu khách sạn luôn lọc theo `user.hotelId` của người đăng nhập, không nhận `hotelId` từ client. Dữ liệu của khách sạn khác trả 404.
- Thao tác cần nhật ký thì gọi `AuditService.record(tx, ...)` trong cùng transaction.
- Tạo khách sạn mới: `npm run hotel:create <mã khách sạn> "<tên>"` trên máy chủ. Chỉ tạo khách sạn (chưa có tài khoản, phòng, giá, khu vực), ghi `hotel.created` vào `platform_audit_log`. Mã đã có thì báo lỗi, không ghi đè. Từng bước tới lúc mở bán: `docs/huong-dan-mo-khach-san-moi.md`.
- Tạo chủ khách sạn đầu tiên, hoặc khi chủ quên mật khẩu: `npm run staff:owner <mã khách sạn> <mã nhân viên> "<tên>"`. Khách sạn chưa có mã thì thêm id khách sạn ở cuối.

### Quản trị toàn hệ thống (`backend/src/platform/`, làm 15/12/2026)
- Dành cho chủ dự án và nhân viên nền tảng, **không phải người của khách sạn**. Tách hẳn khỏi `staff`: bảng `platform_admins`, phiên `platform_admin_sessions`, nhật ký `platform_audit_log` (chỉ thêm), policy `PlatformPolicy`. Không thuộc khách sạn nào, không có quyền nào trong `StaffPolicy`.
- Không có mật khẩu, không có API đăng nhập. Người vận hành chạy trên máy chủ:
  - `npm run platform:admin grant <mã> "<tên>"`: tạo hoặc bật lại quyền, in **một token** (`pa_...`) dùng 12 giờ, chỉ hiện một lần. Token cũ của người đó bị thu hồi. Gửi kèm `Authorization: Bearer <token>`.
  - `npm run platform:admin revoke <mã>`: thôi quyền, đăng xuất mọi phiên.
  - Cả hai ghi `platform_admin.granted`/`platform_admin.revoked` vào `platform_audit_log` (không ghi token).
- Route quản trị hệ thống nằm dưới `/platform/...`, khai bằng `@PlatformAdminRoute()` + `@Can(PlatformPolicy, ...)`. Trên các route này chỉ token quản trị hệ thống được xét: token nhân viên khách sạn (kể cả chủ) bị `401`. Ngược lại token quản trị hệ thống dùng ở route khách sạn cũng bị `401`.
- Web quản trị (`admin_web/`, Flutter Web): đăng nhập bằng cách dán token trên. `GET /platform/me` → `{ code, displayName, expiresAt }` để kiểm token; `POST /platform/logout` thu hồi đúng phiên đang dùng, ghi `platform_admin.logged_out` (gọi lại bằng token đã thu hồi thì `401`, không ghi thêm). Quyền `PlatformPolicy.useOwnSession`.
- Đọc nhật ký hệ thống: `GET /platform/audit-log?limit=50&before=<id dòng cuối trang trước>` (`limit` 1–200, mới nhất trước) → `[{ id, at, action, actorCode, targetType, targetId }]`; `actorCode` `null` là lệnh chạy trên máy chủ. Không trả `details` (có thể chứa địa chỉ email người gửi kênh, mã đơn). Quyền `PlatformPolicy.viewPlatformAuditLog`. Màn **Nhật ký** trong `admin_web/`.

## 12. Quy tắc kênh bán (Richard xác nhận 15/12/2026) [Có]

Thuật ngữ: Richard gọi **"OTA"** là các kênh phòng **ngày** (Agoda, Trip, Traveloka...). **G2J** là kênh phòng **giờ**, tính riêng. Trong code và tài liệu dùng từ chung là **kênh** (`channels`).

### Giá và khuyến mãi G2J
- **Giá gạch là giá ảo.** G2J hiển thị giá cao rồi gạch (3.000k còn 600k). Giá thật là 600k, khoản chênh không ai chịu và không phải doanh thu.
- **Giảm thật do hai bên chịu.** Ví dụ phòng 200k, G2J giảm 20k, khách sạn giảm 10k: khách trả 170k, **tiền về khách sạn 190k** (G2J bù phần của họ).
- Hoa hồng 16,2% và VAT 8% đều tính trên **190k** = giá niêm yết − phần khách sạn tự giảm = khách trả + phần kênh bù.
- Ai chịu phần giảm tuỳ từng chương trình. Mỗi booking phải tách được: khách trả, kênh bù, khách sạn giảm.

### Huỷ
- Kênh phòng ngày: thường phải huỷ trước 48 giờ so với giờ check-in, tuỳ chính sách từng kênh.
- G2J: huỷ được tới trước giờ check-in, trừ loại **không hoàn tiền** (khuyến mãi sâu hơn).
- Booking G2J không hoàn tiền: công nợ vẫn tính dù khách đến hay không (sheet có lệnh riêng khi nhập).

### Gia hạn
- Khách gia hạn trực tiếp với khách sạn, khách sạn thu thêm tại quầy.
- Kênh không có thao tác gia hạn. Khách đặt thêm qua app thì đó là **booking mới** cho ngày kế tiếp.

### Đến trễ
- Phòng giờ: khung giờ cố định, không bù. Đặt 19:00–20:00 mà 19:50 đến thì còn 10 phút. Ở thêm thì khách sạn tính tiền thêm; tiền trả qua kênh chỉ tính cho khung đã đặt.
- Phòng ngày: 14:00 tới 12:00 hôm sau, đến lúc nào trong khung cũng được, không có khái niệm trễ. Đến sát giờ ra thì giờ ra không dời; ở tiếp thì tính tiền thêm.

### Thao tác nội bộ hiện tại
- Khách đến: tạo thẻ phòng trên PMS; trên sheet bấm check-in để ghi công nợ đối soát và nhập thông tin giấy tờ.
- Không đến: `No-show`. Huỷ: `Cancelled`.
