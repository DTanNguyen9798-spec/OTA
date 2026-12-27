# Thiết kế: nhận booking từ kênh qua email (đợt 1: G2J)

Trạng thái: **đang làm**. Lát 2 (đọc hộp thư, API "Cần xem tay") đã có trong `backend/src/intake/`; màn web khai người gửi và map hạng phòng (mục 9, phần 5) đã có; bộ tách thư đơn mới G2J, ezCloud đã có nhưng chưa nối (mục 6); các phần khác theo mục 9 còn chờ. Chủ dự án chốt ngày 19/12/2026:
- Email về một **hộp Gmail riêng** của hệ thống, khách sạn tự chuyển tiếp email của kênh vào đó.
- Email đơn mới về thì hệ thống **giữ phòng ngay**, đơn vào bảng kê ở trạng thái **chờ admin duyệt**.
- Làm **G2J trước**. ezCloud (Agoda, Trip…) làm ở đợt sau (riêng bộ tách thư đã có, mục 6).

Liên quan: `docs/nghiep-vu-khach-san.md` mục 2 ("Luồng booking từ kênh về"), mục 10 (câu 9, 11, 12, 15), mục 12 (quy tắc G2J).

## 1. Luồng

```
G2J gửi email → hộp thư khách sạn → (bộ lọc Gmail tự chuyển tiếp)
  → he.thong+<mã khách sạn>@gmail.com
  → máy chủ đọc hộp thư mỗi 1 phút
  → kiểm người gửi thật → tách nội dung → giữ phòng + xác nhận trong một transaction
  → báo lễ tân (WebSocket + FCM như đơn mới) → bảng kê "Đơn kênh chờ duyệt"
  → admin bấm Duyệt (hoặc Duyệt tất cả) → chờ khách nhận phòng → check-in như cũ
```

## 2. Hộp thư

- Một tài khoản Gmail cho cả hệ thống. **Chủ dự án tự tạo** tài khoản, bật xác minh 2 bước và tạo **mật khẩu ứng dụng**. Mật khẩu ghi vào `backend/.env` (`INTAKE_IMAP_USER`, `INTAKE_IMAP_PASSWORD`), không commit.
- Máy chủ đọc bằng **IMAP** (thư viện `imapflow`). Chọn IMAP thay vì Gmail API vì không cần tạo dự án Google Cloud và màn đồng ý OAuth. Sau này đổi sang Gmail API vẫn giữ nguyên phần sau bước đọc thư.
- **Nhận diện khách sạn** bằng địa chỉ có dấu cộng: `he.thong+MAU@gmail.com` → khách sạn mã `MAU`. Đọc từ header `Delivered-To`/`To`. Mã không khớp khách sạn nào thì cho vào danh sách "cần xem tay".
- Gmail yêu cầu xác nhận địa chỉ nhận chuyển tiếp: thư xác nhận rơi vào chính hộp hệ thống. Đợt 1 thì chủ dự án mở Gmail lấy mã. Chưa làm màn hiện mã.
- Đọc theo UID IMAP, lưu UID cuối đã đọc. Chạy bằng vòng lặp riêng (`intake.worker.ts`), mốc UID cập nhật có điều kiện (xem lát 2 ở dưới). Đọc xong thì gắn nhãn `da-xu-ly` (chưa làm: lát 2 mở hộp thư chỉ đọc), không xoá thư.
- **Bắt buộc khi tạo hộp:** tạo bộ lọc trong hộp hệ thống cho thư gửi tới `he.thong+...` với "Không bao giờ gửi vào thư rác". Máy chủ chỉ đọc hộp thư đến, thư vào Spam là mất im lặng.
- **Chưa dựa vào hộp này để nhận đơn** cho tới khi xong lát tự giữ phòng và báo lễ tân: hiện thư chỉ nằm trong màn "Cần xem tay", không có chuông.

## 3. Chống email giả (quan trọng)

Ai biết địa chỉ hộp thư cũng gửi được thư vào. Thư giả mà được giữ phòng tự động thì quầy mất phòng thật. Vì vậy chỉ **tự giữ phòng** khi qua đủ cả ba điều kiện:
1. Người gửi gốc (`From`) nằm trong danh sách địa chỉ của kênh, cấu hình theo kênh (G2J: **chờ chủ dự án gửi địa chỉ**).
2. Header `Authentication-Results`/`ARC-Authentication-Results` do Gmail ghi có `dkim=pass` cho đúng tên miền của kênh.
3. Thư đi qua đúng hộp thư khách sạn đã đăng ký cho mã đó. Mỗi khách sạn khai một địa chỉ chuyển tiếp, kiểm `X-Forwarded-For`/`Received`.

Thiếu một điều kiện thì thư **không giữ phòng**, chỉ vào "cần xem tay" kèm lý do.

## 4. Dữ liệu (migration mới)

| Bảng/cột | Nội dung |
|---|---|
| `inbound_emails` | `id`, `hotel_id` (null nếu chưa nhận ra), `message_id` **duy nhất**, `received_at`, `sender`, `channel_code`, `kind` (`new`/`cancel`/`change`/`unknown`), `status` (`booked`/`needs_manual`/`ignored`/`duplicate`), `reason`, `booking_id`, `raw_expires_at` |
| `inbound_email_raw` | Nội dung thư gốc, **tách bảng riêng**, chỉ quyền Chủ đọc, **tự xoá sau 30 ngày** (chủ dự án chốt 30 ngày, 24/12/2026). Thư có tên thật và số điện thoại khách. |
| `channel_room_map` | (khách sạn, kênh, tên hạng phòng trong email) → `room_type_id`. Admin khai. Tên chưa khai thì thư vào "cần xem tay". |
| `channel_senders` | (kênh, địa chỉ người gửi, tên miền DKIM, đang bật). Duy nhất theo (kênh, địa chỉ); không xoá, chỉ tắt. Đã có bảng, API `/platform/channel-senders` (quyền `manageChannels`) và màn khai; **chưa dùng để lọc thư** |
| `bookings.intake_email_id` | Đơn tạo từ email nào |
| `bookings.intake_reviewed_at`, `intake_reviewed_by` | Null = **chờ duyệt** |

- **Chống trùng:** đã có ràng buộc duy nhất (khách sạn, kênh, mã đơn). Cùng mã về lần hai (G2J gửi lại hoặc khách sạn chuyển tiếp hai lần) thì ghi `duplicate`, không tạo đơn mới. Thư trùng `message_id` thì bỏ qua ngay.
- Không đổi máy trạng thái `bookings`. Đơn từ email vào thẳng `confirmed`, cờ "chờ duyệt" là cột riêng nên không ảnh hưởng đối soát, check-in hay huỷ.

## 5. Tạo đơn (phần Opus, `booking-core`)

- Dùng lại `hold` + `confirm` nhưng gộp trong **một transaction** với tác nhân hệ thống (`actorId = null`, nhật ký `booking.held`/`booking.confirmed` kèm `source: 'email'`). Không để đơn ở trạng thái `held` 10 phút: kênh đã bán thì không có chuyện khách bỏ ngang.
- Giờ vào/ra lấy đúng từ email (giờ Việt Nam). G2J là phòng giờ nên `stay_type = hour`. Thư G2J ghi qua đêm, theo ngày: chưa có mẫu nên để xem tay (mục 6).
- Giá: ghi `listPriceVnd` và các khoản giảm **chỉ khi email tách rõ** (câu 12 mục 10 còn mở). Gộp chung thì để `null` cho view `booking_settlement` ra `needs_review`. **Không đoán.**
- **Hết phòng** (kênh bán vượt): không giữ được thì vẫn ghi thư là `needs_manual` lý do `no_capacity`, và báo **khẩn** cho lễ tân và chủ (cùng đường báo như đơn mới, kèm SMS/Zalo ngay, không chờ 60 giây). Lễ tân tự xử lý: đổi hạng, gọi kênh.
- Email huỷ, đổi giờ: **chưa có mẫu**, nên đợt 1 nhận ra loại thư theo tiêu đề rồi cho vào "cần xem tay", không tự huỷ hay sửa đơn.

## 6. Tách nội dung email G2J

- **Đã làm (26/12/2026), chưa nối vào luồng đọc thư:** `backend/src/intake/parsers/`, `parseG2jEmail` và `parseEzcloudEmail` nhận chữ của `readableEmail`, trả đơn hoặc mã lý do (`not_new_booking`, `unexpected_format`, `inconsistent`; không kèm nội dung thư). **Không kiểm thư giả** (mục 3): phải kiểm trước rồi mới dùng kết quả.
  - Chỉ nhận đúng tiêu đề đơn mới (được có `Fwd:`, `Fw:` ở đầu). Thư G2J qua đêm, theo ngày chưa có mẫu nên để xem tay.
  - Thiếu dòng tiền hoặc cộng không khớp thì vẫn ra đơn nhưng `amounts` là `null`. G2J chỉ ghi một dòng giảm giá gộp, không tách bên nào chịu.
  - ezCloud: thư chỉ có ngày, không có giờ nhận, trả; một thư có thể có nhiều phòng. Tên kênh bán (`Agoda`, `cTrip`) để nguyên, chưa đổi sang mã kênh.
  - Nhãn lặp, giá trị ngắt dòng, gói giá đổi giữa các đêm đều để xem tay. Kênh có mã hoá ký tự HTML trong tên, ghi chú của khách hay không thì chưa biết: kiểm trên thư gốc trước khi nối.
  - **Khi nối:** `readableEmail` ưu tiên phần `text/plain`, mà mẫu hiện có chỉ có HTML. Phải thử với phần `text/plain` của thư thật; khác bố cục thì đọc phần HTML.
- Theo mẫu đã thấy (14/12/2026), email G2J song ngữ, có: mã đặt phòng, loại phòng, loại đặt (Giờ), giờ nhận ~ trả, tiền phòng, phụ thu, tiền sản phẩm, phí dịch vụ, giảm giá, số tiền thanh toán, tình trạng thanh toán, tên khách.
- Test dùng **mẫu đã xoá tên và số điện thoại thật** (`backend/test/fixtures/email/g2j-*.eml`). Không chép tên khách vào code, test hay log.
- Thiếu trường bắt buộc (mã đơn, hạng phòng, giờ vào/ra) thì `needs_manual`, không tạo đơn.

## 7. Giao diện

- **App Lễ tân, màn "Đơn kênh chờ duyệt"** (chỉ quyền `approveChannelBookings` đã có trong code, mặc định Chủ theo mục 11):
  - mỗi đơn: mã đơn kênh, hạng phòng, giờ vào/ra, số tiền trong email, tên theo quy tắc ẩn danh;
  - nút **Duyệt** và **Duyệt tất cả**; nút **Huỷ đơn** dùng luồng huỷ có sẵn;
  - tab **Cần xem tay**: thư không tạo được đơn, kèm lý do. Nút "Nhập đơn kênh" mở form có sẵn, điền trước số liệu đọc được.
- **Web quản trị:** khai `channel_senders` theo kênh (quản trị hệ thống, dùng chung mọi khách sạn, mục 4) và `channel_room_map` theo khách sạn.
- Chưa duyệt vẫn **check-in được** (khách đến thì không bắt chờ). Chủ dự án chốt 24/12/2026; hết phòng thì báo lễ tân và chủ là đủ.

## 8. Riêng tư

- Log và thông báo chỉ có mã đơn, mã khách sạn, lý do. Không có tên, số điện thoại hay nội dung thư.
- Tên khách trong email ghi vào `guest_full_name` như đơn nhập tay (quy tắc ở `CLAUDE.md`). Số điện thoại **không lưu** ở đợt 1.
- Thư gốc tự xoá theo `raw_expires_at` (cột nằm ở `inbound_email_raw`, 30 ngày từ lúc thư về; máy chủ dọn lúc khởi động rồi mỗi giờ). Chỉ lưu thư nhận ra khách sạn, tối đa 256 KB đầu.
- Đọc thư gốc: `GET /inbound-emails/:id/raw` → `{ id, content, truncated, expiresAt }`, chỉ Chủ của đúng khách sạn (`viewRawEmails`, không cấp riêng được). Mỗi lần xem ghi `inbound_email.raw_viewed` (chỉ mã thư). Thư của khách sạn khác hoặc không rõ khách sạn: `404` như không có. Quá hạn, đã xoá hoặc không lưu: `404 raw_email_gone`. Khách sạn đang bật ẩn danh: `409 guest_anonymous` (thư có tên và số điện thoại; tự chọn 24/12/2026 theo quy tắc ẩn danh, chưa hỏi chủ dự án). `content` là chữ thô đã giải mã (`readable-email.ts`): các header From, Reply-To, To, Cc, Date, Subject và nội dung, ưu tiên `text/plain`, không có thì bỏ thẻ HTML; bỏ tệp đính kèm và bản trùng, ghi `[đã bỏ N phần]` ở cuối. Không tìm được phần chữ, hoặc thư quá nhiều tầng/phần, thì trả nguyên thư gốc. Muốn xem đủ header thì tìm trong hộp thư. App không dựng HTML.

## 9. Chia PR

1. Migration và bộ tách G2J kèm test mẫu (Sonnet). **Bộ tách thư đơn mới đã có (26/12), chưa nối:** `backend/src/intake/parsers/`. Còn thiếu mẫu huỷ, đổi giờ và thư chưa chuyển tiếp tay.
2. Đọc hộp thư IMAP, nhận diện khách sạn, chống email giả (Opus: bảo mật).
   - Lát 2 (23/12/2026), code ở `backend/src/intake/`: mọi thư vào "cần xem tay", chưa chống thư giả, chưa nối bộ tách nội dung. Khác mục 2 và 4: hộp thư mở **chỉ đọc** nên không gắn nhãn `da-xu-ly`; `inbound_emails` không lưu tiêu đề và nội dung (thư gốc ở bảng riêng, mục 8); chống trùng theo **(`message_id`, khách sạn)** để một thư gửi hai khách sạn không mất ở khách sạn thứ hai; `status` mới có `needs_manual`/`handled`, các cột còn lại thêm ở lát sau. Chạy bằng vòng lặp riêng (`intake.worker.ts`) và cập nhật mốc UID có điều kiện, không dùng `@nestjs/schedule`/`@nestjs/locks`.
   - **Thư không đọc được:** FETCH 15 giây không có thêm thư, hoặc trả thiếu một thư vẫn còn trong hộp, thì ghi các thư đứng trước thư đó rồi lượt sau đọc riêng nó. Đọc riêng 3 lần vẫn không được thì ghi một dòng "cần xem tay" lý do `unreadable` (không có người gửi, mã thư là băm của UID, giờ là lúc bỏ qua) cho quản trị hệ thống, rồi đọc tiếp. Lỗi kết nối, đăng nhập, SEARCH không tính. Đang FETCH mà đứt kết nối thì vẫn ghi các thư liền mạch đã nhận, lượt sau đọc riêng thư kế tiếp; thư lần nào cũng làm đứt kết nối thì **không tự bỏ qua**: hàng đợi dừng ở đó, log ghi UID mỗi lượt để người vận hành xử lý. Số lần đếm giữ trong bộ nhớ, khởi động lại thì đếm lại.
   - **Báo hộp thư kẹt:** `GET /platform/inbound-emails/mailbox` trả `stuck` khi hộp đang dùng không có lượt đọc nào thành công quá 10 phút (`inbound_mailboxes.updated_at`, đổi cả khi hộp trống), kèm giờ đọc được gần nhất, không trả địa chỉ hộp. Màn "Thư đến" của web quản trị hiện cảnh báo; chưa cấu hình hộp thư (để trống cả hai `INTAKE_IMAP_*`) thì không hiện gì. Điền dở hoặc sai thì trả `misconfigured: true` (chỉ là cờ, không kèm giá trị hay lý do; lý do nằm trong log máy chủ) và màn này hiện cảnh báo riêng.
   - API: `GET /inbound-emails`, `POST /inbound-emails/:id/handled` (quyền `approveChannelBookings`); thư không nhận ra khách sạn ở `/platform/inbound-emails` (quản trị hệ thống).
3. Tạo đơn từ email, báo hết phòng (Opus, `booking-core`).
4. Màn chờ duyệt và cần xem tay trên app Lễ tân, quyền `approveChannelBookings` (Sonnet; review Opus).
5. Màn khai người gửi và map hạng phòng trên web quản trị (Sonnet).

## 10. Cần chủ dự án trả lời / gửi

1. **2–3 email G2J thật** dạng `.eml` (trong Gmail: ⋮ → Tải thư xuống), gồm đơn mới, **huỷ**, **đổi giờ** nếu có. Thay tên và số điện thoại khách bằng chữ giả trước khi gửi.
2. Địa chỉ người gửi của G2J.
3. Hộp thư của khách sạn Richard là Gmail hay loại khác (để hướng dẫn đặt chuyển tiếp)?
4. ~~Giữ thư gốc bao nhiêu ngày (đề xuất 30)?~~ Chốt 24/12/2026: 30 ngày (đã làm).
5. ~~Đơn chưa duyệt có cho check-in không (đề xuất: có)?~~ Chốt 24/12/2026: có.
6. ~~Hết phòng khi đơn kênh về: báo khẩn như mục 5 có đủ không?~~ Chốt 24/12/2026: đủ.
