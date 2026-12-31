# Thiết kế giao diện và hiệu ứng (24/12/2026)

Chủ dự án yêu cầu 24/12/2026: xem cách các OTA và PMS làm giao diện, rồi làm lại giao diện, hiệu ứng của toàn bộ web và app cho chuyên nghiệp, hợp thị hiếu, mượt, không lag, không treo. Chủ đề **tình yêu và chữa lành**; sản phẩm chính là khách sạn tình yêu và homestay. PMS phải chuyên nghiệp và đủ nghiệp vụ.

**Khách mục tiêu: 18–50 tuổi.** Không thiết kế, viết chữ hay chọn hình để thu hút người dưới 18 tuổi (không hoạt hình, linh vật, trò chơi, huy hiệu kiểu học sinh). Không đổi điểm này kể cả khi có yêu cầu mở độ tuổi xuống dưới 18.

Phần 1–4 là hướng thiết kế do Claude đề xuất, chủ dự án review sau; đổi được. Phần 5 là kết quả nghiên cứu.

## 1. App Khách: ấm, kín đáo, dễ đặt
- Cảm giác: ấm, yên, riêng tư. Không hình khêu gợi, không tim bay, không đỏ hồng chói. Biểu tượng app và thông báo vẫn trung tính (nguyên tắc riêng tư).
- Màu (đã kiểm tương phản, chữ đều từ 6:1 trở lên):

| Vai trò | Sáng | Tối |
|---|---|---|
| Chính (nút, giá) | `#8F3A5B`, chữ trắng | `#F2AFC4`, chữ `#4A1229` |
| Nền chính nhạt | `#F9DFE7`, chữ `#4A1229` | `#6B2743`, chữ `#FFD9E4` |
| Chữa lành (còn phòng, thành công) | `#3F6B57`, nền `#DCEBE2`, chữ `#14362A` | `#A9D3BE` |
| Nền màn / thẻ | `#FBF6F2` / trắng | `#181215` / `#241B20` |
| Chữ / chữ phụ | `#2A1F24` / `#6A5A61` | `#F1E6E9` / `#C4B3BA` |

- Chữ: phông hệ thống, không tải phông ngoài. Thân 16, phụ không dưới 13, tiêu đề màn 22–24, giá 20 đậm. Phải dùng được khi người dùng phóng chữ 1,3 lần.
- Mỗi màn một nút chính, nằm trong tầm ngón cái (dính đáy), cao từ 48.
- Luôn thấy: giờ nhận–trả, tổng giá, còn mấy phòng. **Không tạo áp lực giả** (không "10 người đang xem", không đếm ngược trừ 10 phút giữ chỗ thật).
- Không có dữ liệu thì không vẽ: chưa có đánh giá, tiện ích, ảnh thật thì không hiện số hay ảnh giả.

## 2. App Đối tác (PMS): rõ, nhanh, dày thông tin
- Giữ màu xanh ngọc hiện có, nền trung tính. Màu mạnh chỉ dành cho trạng thái phòng, đơn mới và lỗi; trạng thái luôn có chữ.
- Đã làm (`home_shell.dart`, `shell_menu.dart`): thanh trên không còn biểu tượng trần; menu có chữ theo nhóm: **Vận hành** (phòng, đơn, theo giờ, khách cũ, khai lưu trú), **Tiền** (duyệt, đối soát, khoá kỳ, báo cáo kênh), **Bán phòng** (giá, giá riêng, số mở bán, thư kênh), **Quản lý** (nhân viên, cài đặt, nhật ký). Màn rộng dùng thanh bên, màn hẹp dùng ngăn kéo. Quyền xem từng mục giữ nguyên như hiện nay.
- Đơn mới và nút "Nhận đơn" luôn ở trên cùng, không bị lời nhắc khác đẩy xuống. Nhận đơn vẫn một chạm.
- Sơ đồ phòng: thêm lọc theo tầng, hạng, trạng thái; ô hiện giờ ra và thời gian còn lại; cỡ ô chọn được (gọn/vừa).
- Số tiền canh phải, chữ số đều cột (`FontFeature.tabularFigures`).

## 3. Web quản trị
Cùng khung với app Đối tác: thanh bên có chữ, bảng có tìm kiếm, trạng thái rỗng/lỗi rõ ràng, hỏi lại trước thao tác khó hoàn tác.

## 4. Hiệu ứng và độ mượt (bắt buộc)
- Chạm: 100–120 ms. Đổi trạng thái: 150–200 ms. Chuyển màn, mở bảng: 220–300 ms. Dùng `easeOutCubic` khi vào, nhanh hơn khi ra. Không có hiệu ứng lặp vô hạn ngoài khung xương lúc tải.
- Hiệu ứng làm màn sinh động (chủ dự án cho thêm 25/12, app Khách): chỉ loại có giới hạn, chạy vài nhịp rồi dừng, màn hiện lại mới chạy lại; mỗi màn không quá 2–3 chỗ động; giảm chuyển động thì đứng yên. Đang dùng: `ShineBadge` (quét sáng 0,8s một lần), `PulseDot` (3 nhịp, tối đa 2 thẻ đầu), biểu tượng loại ở nảy một lần khi chọn, băng thông tin 5s (hai vòng rồi dừng, chạm thì dừng). Nội dung băng và tấm giới thiệu lần đầu chỉ là điều app đang làm thật; không khuyến mãi, giá gạch hay nhãn "Mới" bịa; không bong bóng nổi che giá hay nút.
- Chỉ động `transform` và `opacity`. Dùng `FadeTransition` thay cho `Opacity` trong builder. Không `BackdropFilter`, không bóng lớn trong danh sách cuộn. `ShaderMask` của khung xương phải dừng ngay khi có dữ liệu.
- Danh sách dài dùng `ListView.builder`/`SliverList`; ảnh đặt `cacheWidth`; phần đếm giờ bọc `RepaintBoundary` và chỉ vẽ lại chính nó.
- Tôn trọng "giảm chuyển động" (`reduceMotion`) ở **cả ba** app.
- Không treo: mọi lời gọi mạng có thời hạn, có trạng thái đang tải, lỗi kèm "Thử lại"; bấm hai lần không gửi hai lần; tải lại không xoá dữ liệu đang hiện.
- Hiệu ứng không được làm chậm việc nhận đơn, giữ chỗ hay thu tiền.

## 5. Kết quả nghiên cứu OTA và PMS
Bổ sung 28/12/2026 (Agoda, Go2Joy, Trip bản đối tác và ezCloud, từ ảnh của chủ dự án): `phan-tich-kenh-ota-pms.md`.

Xem ngày 24/12/2026 bằng trình duyệt, không đăng nhập, không đặt phòng. **[QS]** = nhìn thấy ở họ, **[SL]** = suy luận. Trình duyệt bật giảm chuyển động, nên thời lượng hiệu ứng lấy từ CSS khai báo, chưa ai đo độ mượt thật.

Xem được: Go2Joy, Dayuse, Airbnb, Booking, Trip.com (một phần), Agoda (một phần), KiotViet, Cloudbeds, Mews (chủ yếu chữ). Không xem được: Traveloka, HappyHotel, Luxstay, HANZ, giao diện Little Hotelier và ezCloud. Màn giữ chỗ và đơn của tôi của họ cũng chưa xem.

### 5.1 App Khách
Nên học:
1. Thanh đáy dính ở trang phòng: giá tổng của khung giờ đã chọn và một nút giữ phòng [QS Airbnb].
2. Chọn giờ trong một tấm trượt: ngày → giờ vào → số giờ, đáy tóm tắt "14:00–16:00 · 2 giờ · giá"; có chip nhanh (Bây giờ, 2 giờ, 3 giờ, qua đêm) [QS Dayuse nhóm theo khung giờ; chip là SL].
3. Một giá cuối ngay ở danh sách; thẻ phòng ghi trả ở đâu, huỷ đến lúc nào [QS Dayuse, Airbnb].
4. Khung xương đúng hình thẻ thật, giữ nguyên khung khi ảnh về; không có màn logo chờ [QS Airbnb, Trip].
5. Dải cam kết riêng tư cạnh nút đặt. Chỉ hứa điều app đang làm; ẩn danh phụ thuộc nút bật/tắt [SL].
6. Tấm nội dung bo góc đè lên ảnh, có đếm ảnh [QS Airbnb]. Chỉ khi có ảnh thật.
7. Màn rỗng và lỗi bằng tiếng Việt, luôn có nút đi tiếp [QS trang 404 Dayuse].
8. Đơn của tôi: mã check-in lớn, trạng thái theo bước [SL].

Nên tránh [QS]: giá và giờ bị cắt ở màn 375 (Go2Joy); nhãn bị cắt; "chỉ còn 1–2 phòng" ở gần mọi thẻ, giá gạch chồng nhãn (Trip, Booking); popup đăng nhập hay tải app che nội dung; nút nổi che thẻ; xin vị trí ngay lúc mở.

Số đo tham khảo: chữ 12/14/16/22; khoảng cách 4/8/12/16/24; bo 12 cho thẻ, 20 cho tấm trượt; vùng chạm từ 48. Đường cong `Cubic(0.2, 0, 0, 1)`, 150 ms khi nhấn, 250 ms cho tấm trượt và chuyển màn.

### 5.2 App Đối tác
1. Chip trạng thái phòng có số lượng, bấm để lọc; nhóm theo tầng [QS KiotViet].
2. Chi tiết đơn có một nút chính đổi theo giai đoạn (Nhận đơn, Check-in, Trả phòng); việc phụ vào "⋯", "Huỷ" tách riêng [QS Cloudbeds]. Màn rộng mở ở khung bên phải, sơ đồ phòng vẫn thấy (đã làm phần khung bên phải trong `booking_detail.dart`: từ 1000 px, rộng 420 px; hẹp hơn vẫn là hộp giữa màn, bấm ra ngoài thì đóng, có đơn mới khác thì nhắc kèm nút "Nhận đơn" trên đầu khung).
3. Màu theo mức cần làm: quá giờ nổi nhất, khách trễ màu hổ phách, đang ở dịu hơn; luôn kèm chữ hoặc biểu tượng [QS Mews].
4. Ô phòng: tên hiện theo quy tắc ẩn danh, giờ ra, thời gian còn lại [QS KiotViet].
5. Lịch giờ: vạch "bây giờ", nút về hiện tại, sọc chéo cho phòng khoá, chạm ô trống để tạo đơn điền sẵn phòng và giờ [QS Cloudbeds, Mews].
6. Đã làm: nhịp 1 giây (`_clock` trong `home_shell.dart`) chỉ vẽ lại phần thân, thanh bên bọc `RepaintBoundary` [SL từ code, chưa đo].
7. Lời nhắc thu thành dải gọn; riêng đơn mới giữ to [SL].

### 5.3 Nghiệp vụ PMS còn thiếu
| Nghiệp vụ | Tình trạng |
|---|---|
| Buồng phòng (bẩn, sạch, bảo trì) | Có bản nhỏ (25/12): "Chưa dọn", "Đã dọn xong", "Dọn gấp"; hỏng thì khoá tạm hoặc ngừng phòng. Chưa có việc của nhân viên buồng phòng, lịch bảo trì |
| Kết ca, quỹ, bàn giao | Có bản nhỏ (25/12): một két mỗi ca, khoản chi từ két, phiếu kết ca. Chưa có: ghi chú bàn giao, nhiều két |
| Minibar, dịch vụ thêm | Thiếu |
| Báo cáo ngày | Có bản nhỏ (24/12): lượt vào/ra, tiền ghi nhận, huỷ, không đến |
| Công suất, doanh thu trung bình mỗi phòng | Thiếu |
| Quét giấy tờ, gửi cổng khai lưu trú | Thiếu |
| Đơn kênh tự về, hoá đơn, chi phí, đối soát EZCloud | Chờ tài liệu, không tự đặt quy tắc |

## 6. Cách làm trên cloud
- Mỗi việc ở "Sẵn sàng" của `docs/cloud/hang-cho.md` là một PR. Làm phần nền (theme, hiệu ứng) của từng app trước, rồi chạy song song các màn không chung file.
- **Chỉ đổi cách trình bày.** Không đổi API, luồng giữ chỗ, tính tiền, phân quyền, ẩn danh. Cần đổi thì tách PR riêng theo luật vùng cấm.
- Test cũ phải đạt. Chỉ sửa test khi câu chữ hoặc bố cục cố ý đổi. Thêm test: màn rộng 320 và phóng chữ 1,3 không tràn; bật giảm chuyển động không còn hiệu ứng; bấm hai lần chỉ gửi một.
- Chụp màn hình trước và sau (bản web dựng tạm nếu chạy được) đính vào PR để chủ dự án xem.
- Cloud không có giả lập Android: ghi "chưa thử máy thật", không ghi "đã mượt" khi chưa đo.
- Không chép ảnh, logo, câu chữ, biểu tượng riêng của trang khác.
