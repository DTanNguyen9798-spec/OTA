# Phân tích giao diện kênh OTA và PMS (28/12/2026)

Nguồn: thư mục Drive và `Downloads\OTA` của chủ dự án (ảnh màn hình và bài phân tích Agoda, Go2Joy, Trip, ezCloud), cộng ảnh chụp app trong `docs/scan-giao-dien` (chỉ có trên máy, không đưa lên git). Bổ sung cho mục 5 của `thiet-ke-giao-dien.md`.

**[QS]** nhìn thấy trên ảnh, **[SL]** suy luận. Ảnh gốc có tên, số điện thoại khách thật: không đính vào PR, không chia sẻ.

## 0. Đã xem được gì

| Kênh | Web đối tác | App đối tác | Phía khách |
|---|---|---|---|
| Agoda | 40 ảnh, đủ nhóm | Không có ảnh | App: trang chủ, tìm, kết quả, lọc. Web: trang khách sạn, bước đặt 1/3 |
| Go2Joy | 32 ảnh, đủ nhóm | 26 ảnh; màn đơn, phòng chủ yếu đang tải | Không có trong bộ này |
| Trip eBooking | 32 ảnh, đủ nhóm | Không có ảnh | Không có ảnh |
| ezCloud | 35 ảnh | Không có ảnh | Không áp dụng |

Booking và Traveloka: chưa có ảnh nào. Mọi nhận xét dựa trên ảnh tĩnh, chưa ai thao tác thật để đo tốc độ.

## 1. Nhận xét từng kênh

### Agoda (web đối tác)
- **Mạnh [QS]:** lưới ngày × hạng phòng gộp đã đặt, còn lại, giá, ô không bán được tô hồng kèm chú thích. Chi tiết đơn mở ở ngăn bên phải, có khối tóm tắt cố định. Danh sách đơn có tìm, chip lọc, xuất CSV. Có công cụ thử giá sau khi cộng dồn khuyến mãi.
- **Yếu [QS]:** popup quảng cáo đè lên Lịch giá và trang chi trả. Trợ lý nổi che nút. Khuyến mãi cộng dồn tới 58% chỉ lộ ra khi tự chạy công cụ thử. Dòng chi trả bằng 0 không ghi lý do.
- **Phía khách [QS]:** thời lượng ghi ngay dưới giá, tấm sắp xếp gọn, khung xương đúng hình thẻ. Đổi lại là áp lực dày đặc ("Only 1 left", đếm ngược, nhiều lớp mã giảm) và nút nổi che thẻ.

### Go2Joy (web và app đối tác)
- **Mạnh [QS]:** hợp nghề nhất. Lưới **30 phút × hạng** gộp tình trạng, đã đặt, còn lại, giá, sửa tại chỗ. Mỗi loại đặt một màu cố định (giờ, đêm, ngày). Đối soát đi từ kỳ xuống đơn, có mốc lịch sử, chú thích dấu cộng trừ, tải Excel.
- **Yếu [QS]:** app là bản web thu nhỏ: bảng phải cuộn ngang, mã đơn và tên hạng gãy giữa chữ, nút trợ lý che nội dung, màn rỗng lẫn với đang tải.

### Trip eBooking (web đối tác)
- **Mạnh [QS]:** trang chủ trả lời ngay "hôm nay ai đến, ai đi". Lịch có công tắc mở bán và chú giải. Tiền chờ rút tách khỏi tiền đã trả. Trang cài đặt dài có mục lục. Có phần kiểm tra máy đã nhận được thông báo chưa.
- **Yếu [QS]:** danh sách đơn không ghi số đêm. Lịch không nói vì sao phòng bị đóng. Hướng dẫn phủ tối màn hình. Nhiều chữ mời mua dịch vụ.

### PMS ezCloud (web)
- **Mạnh [QS]:** ô phòng có khách hiện luôn tên và giờ vào ra. Bấm ô là ra đúng việc cần làm (trả phòng, chuyển phòng, thêm dịch vụ). Màn thu tiền tách Cần trả, Đã trả, Còn lại.
- **Yếu [QS]:** đỏ và xanh lá tô đặc mọi ô nên việc gấp không nổi lên. Lượt vài giờ trên timeline chỉ còn một vạch. Ô tiền mặc định 0. Mất kết nối phải tự bấm nối lại. Báo cáo kiểu trang in, bị cắt ngang.

## 2. So với app của mình

| Tiêu chí | Kênh làm tốt nhất | App mình trước 28/12 |
|---|---|---|
| Nhận đơn mới | – | Hơn: một chạm, luôn trên cùng, có chuông |
| Khách vãng lai theo giờ | ezCloud khoảng 3 chạm [SL] | Hơn: 2 chạm |
| Màu theo mức cần làm | – | Hơn ở sơ đồ phòng; kém ở lịch giờ |
| Tên khách trên ô phòng | ezCloud | Chưa có |
| Danh sách đơn đủ thông tin | Go2Joy, Agoda | Thiếu kênh, loại đặt, giá, lọc hôm nay |
| Tiền hiện ra lúc trả phòng | ezCloud | Chưa có, phải vào menu ⋯ |
| Đối soát dễ đọc, xuất được | Go2Joy | Còn chữ tắt, không xuất được |
| Lưới tồn phòng và giá | Go2Joy, Agoda, Trip | Chưa có |
| Đặt theo giờ phía khách | – | Hơn Agoda: chọn cả giờ vào và số giờ |
| Ảnh phòng thật phía khách | Agoda | Thiếu: chỉ một ảnh mỗi hạng |

## 3. Không học theo
- Giá gạch, "chỉ còn 1", đếm ngược giá, mã giảm chồng nhiều lớp.
- Popup, trợ lý, quảng cáo đè lên màn đang làm việc.
- Ép bảng của web vào điện thoại.
- Tô đặc mọi trạng thái phòng.

## 4. Đợt nâng cấp 28/12 (chỉ giao diện, không đổi API)
**App Đối tác**

| Màn | Đã làm | Học từ |
|---|---|---|
| Đơn | Dòng đơn có loại đặt, thời lượng, kênh, giá, "Không hoàn tiền". Lọc "Đến hôm nay", "Trả hôm nay", loại đặt, kênh; "Đã huỷ" tách riêng. Tìm được theo số phòng | Trip, Agoda, Go2Joy |
| Sơ đồ phòng | Tên khách trên ô (theo quy tắc ẩn danh), ô không cao thêm. "Đang trống" ghi số chưa dọn | ezCloud |
| Theo giờ | Nhóm theo hạng, có "Trống x/y". Hổ phách chỉ dành cho khách trễ, đơn chưa tới giờ dùng màu dịu | ezCloud (tránh lỗi của họ) |
| Chi tiết đơn | Thẻ tóm tắt đầu màn, các bước của đơn, "Giá và khoản thu" thấy ngay | Agoda, Trip |
| Trả phòng | Hiện Giá, Đã thu, Còn lại, nút "Thu tiền". Tải tiền chậm hay lỗi vẫn trả phòng được | ezCloud |
| Khoá phòng, số mở bán | Hoàn tác sau khi khoá (chỉ khoá của chính mình). Hiện số còn trống cạnh ô nhập | Go2Joy |
| Bảng giá, giá riêng | Lưới giá dễ so. Tóm tắt trước khi lưu. Hỏi lại khi đóng form đang sửa dở | Agoda |
| Đối soát G2J | Bỏ chữ tắt, ghi rõ ai trả ai, lọc, tìm mã, "Sao chép bảng" dán vào Google Sheet | Go2Joy |
| Cài đặt | Mục lục, nút "Nghe thử chuông" | Trip |

**App Khách**

| Màn | Đã làm | Học từ |
|---|---|---|
| Tìm phòng | Chip 2, 3, 4 giờ ngay thẻ tìm. Sắp theo giá thấp hoặc gần trung tâm. Ghi rõ giá là của cả khung giờ | Agoda |
| Khách sạn | Thẻ "Trước khi đặt" gom các lưu ý. Đầu trang dùng ảnh hạng phòng nếu có | Agoda web |
| Giữ chỗ | Khung giờ và tổng tiền ngay trên nút xác nhận | Agoda web |

**"Còn lại" tính thế nào:** giá khách trả trừ tiền phòng đã thu (cả hai do máy chủ tính, đã trừ hoàn). Không hiện con số này khi chưa đủ giá, kênh có thể đã thu hộ, có phòng huỷ hoặc không đến, hoặc có chuyển khoản có thể chưa duyệt. Bật cọc cho app Khách thì phải xem lại chỗ này (`remainingToCollect` trong `payments_dialog.dart`).

**Chưa làm trong đợt này:** nút "Thu tiền" ngay sau khi nhận khách vãng lai (lệnh nhận khách chưa trả mã đơn), menu nhanh khi nhấn giữ ô phòng, trạng thái thông báo đẩy trong Cài đặt.

## 5. Việc tiếp theo, cần sửa máy chủ
Xếp theo giá trị:
1. **Lưới tồn phòng và giá** (hạng × ngày, xem sâu tới 30 phút): đã đặt, còn lại, đang khoá kèm lý do, giá. Cả ba kênh đều lấy đây làm màn chính. Cần API đọc gộp.
2. **Tính thử giá:** chọn giờ vào và số giờ, máy chủ trả giá cuối và luật giá nào thắng. Tránh lỗi kiểu khuyến mãi cộng dồn mà không ai biết.
3. **Đã thu / chưa thu ngay trên dòng đơn.** Cần thêm trường vào danh sách đơn.
4. **Bộ ảnh nhiều tấm cho khách sạn và hạng phòng.** Cần nơi lưu ảnh và màn tải ảnh.
5. **Lịch sử của riêng một đơn** (ai làm gì, lúc nào).

## 6. Cần người có chuyên môn xem
Bài scan Agoda trên Drive ghi các điều khoản hợp đồng có thể liên quan tới việc bán giá hoặc ưu đãi riêng trên app (5.1(b), 5.7, 16.8, 18.1(g)). Đây là tóm tắt, chưa phải kết luận pháp lý. Nên hỏi trước khi làm khuyến mãi đặt trực tiếp.

## 7. Câu hỏi cho chủ khách sạn
Mỗi câu có ví dụ để dễ hình dung. **Claude đề xuất** là cách app đang hiểu hoặc khuyến nghị, chỉ để chủ khách sạn xem và sửa, chưa phải quyết định. Chủ khách sạn ghi câu trả lời vào chỗ trống; không biết thì ghi "chưa rõ".

**A. Bán và giá**

1. Khách sạn có bán theo giờ, qua đêm, theo ngày trên app không? Ví dụ: khách vào 22:00, ra 12:00 hôm sau: tính là "qua đêm" hay 14 giờ?
   - **Claude đề xuất:** giữ ba loại như hiện có. Qua đêm tính theo đêm, không tính theo giờ.
   - **Chủ khách sạn trả lời:** ____________________

2. Giá đã báo khách gồm những gì? Ví dụ: 160.000 đ cho 2 giờ, khách ở thêm 30 phút thì thu thế nào? Có phụ thu cuối tuần, phụ thu người thứ ba không?
   - **Claude đề xuất:** giá đã báo chỉ là tiền phòng cho đúng khung giờ. Giờ thêm và phụ thu ghi riêng, thu tại quầy, không gộp vào giá trên app (đúng với lời ghi hiện nay).
   - **Chủ khách sạn trả lời:** ____________________

3. Khuyến mãi trên app giảm tối đa bao nhiêu, có cộng dồn với khuyến mãi của Agoda hoặc G2J không? Ví dụ: Agoda giảm 20%, app giảm thêm 10%: khách trả 72% hay 80% giá gốc?
   - **Claude đề xuất:** chưa làm khuyến mãi trên app. Khi làm, không cộng dồn với kênh khác và phải hỏi luật pháp trước (xem câu 4).
   - **Chủ khách sạn trả lời:** ____________________

4. Có muốn giá trên app thấp hơn giá trên Agoda không? Hợp đồng Agoda có điều khoản về giá ngang nhau. Bản tóm tắt ghi điều khoản này không áp cho cơ sở ở Việt Nam, nhưng phần còn lại chưa đọc hết. Cần người rành pháp lý đọc bản gốc trước khi làm khuyến mãi đặt trực tiếp.
   - **Claude đề xuất:** nhờ luật sư đọc trước; đến lúc đó mới quyết giá app.
   - **Chủ khách sạn trả lời:** ____________________

**B. Tiền**

5. Khách trả tiền vào đâu: thẳng tài khoản khách sạn, hay qua tài khoản trung gian? Ví dụ: khách đặt 160.000 đ trên app, tiền về tài khoản nào, ai giữ?
   - **Claude đề xuất:** thẳng tài khoản khách sạn, app không giữ tiền (đúng với tài liệu dự án). Cần khách sạn cho biết tài khoản và cách đối soát.
   - **Chủ khách sạn trả lời:** ____________________

6. Có nhận thẻ không, có cho trả sau không? Ai xuất hoá đơn cho khách trên app?
   - **Claude đề xuất:** chưa làm trả sau. Hoá đơn do khách sạn xuất theo số tiền khách thực trả.
   - **Chủ khách sạn trả lời:** ____________________

7. Khách trả trễ hoặc phát sinh tiền tại quầy: ghi vào kỳ đối soát theo giờ quầy bấm, hay theo ngày khách trả?
   - **Claude đề xuất:** giữ như hiện nay: theo giờ quầy bấm trả. Đơn trả sau nửa đêm ngày 15 sang kỳ sau. Chủ khách sạn có muốn sửa giờ trả thực tế không?
   - **Chủ khách sạn trả lời:** ____________________

8. Ô giảm giá để trống có phải hiểu là 0 không? Hiện chỉ khi nhập đủ ba ô giá thì app mới tính được số "Còn lại" khi trả phòng.
   - **Claude đề xuất:** ô trống là 0. Như vậy lễ tân không phải nhập số 0 mỗi lần.
   - **Chủ khách sạn trả lời:** ____________________

9. App khách có đòi cọc không? Hiện app không thu tiền khi đặt. Nếu cần cọc: bao nhiêu phần trăm, hoàn lại khi nào?
   - **Claude đề xuất:** chưa cọc. Muốn có thì làm sau, sau khi có cổng thanh toán.
   - **Chủ khách sạn trả lời:** ____________________

**C. Kênh bán**

10. Agoda, G2J, Trip đang nối với ezCloud thế nào? Ví dụ: app bán phòng 101 lúc 14:00 nhưng Agoda vẫn hiện còn phòng: ai đóng phòng trên kênh, đóng bằng tay hay tự động?
    - **Claude đề xuất:** hiện lễ tân hoặc ezCloud đóng tay. Hướng đi là app tự đẩy số phòng sang kênh, nhưng chưa làm và chưa rõ kênh nào nhận được.
    - **Chủ khách sạn trả lời:** ____________________

11. Kênh nào để khách trả thẳng khách sạn, kênh nào thu hộ tiền khách? Hiện app coi quầy, app Khách và tin nhắn là trả thẳng.
    - **Claude đề xuất:** đúng như hiện nay. Các kênh khác mặc định là có thể đã thu hộ, nên không tự tính "Còn lại".
    - **Chủ khách sạn trả lời:** ____________________

12. Hoa hồng và phí dịch vụ G2J tính trên giá trước hay sau khuyến mãi? Ví dụ: giá 100 $, khuyến mãi 10%, khách trả 90 $, hoa hồng 18 $ là tính trên 90 $ hay trên 100 $?
    - **Claude đề xuất:** hỏi kế toán G2J. Trên bảng đối soát, máy chủ đang tính theo số đã trừ khuyến mãi (90 $), nhưng cần xác nhận.
    - **Chủ khách sạn trả lời:** ____________________

**D. Vận hành**

13. Lễ tân cần nhìn lưới phòng theo bao nhiêu ngày tới: 7 hay 14? Cần thấy những gì: trống, đã đặt, đang khoá, giá?
    - **Claude đề xuất:** 14 ngày, gồm trống, đã đặt, đang khoá và giá. Việc này cần máy chủ đọc gộp, nên làm sau.
    - **Chủ khách sạn trả lời:** ____________________

14. Trả phòng sớm thì phòng bán lại được ngay không, hay phải dọn xong trước? Dọn thường mất bao lâu, ví dụ 20 phút?
    - **Claude đề xuất:** phòng vẫn bán được ngay, dọn trong khoảng thời gian đệm; nếu khách trả muộn và sát khách kế tiếp thì nhắc "Dọn gấp" (đã làm).
    - **Chủ khách sạn trả lời:** ____________________

15. Khi chuyển phòng hoặc gia hạn giờ, có cần ghi lịch sử không, và ai được làm việc đó?
    - **Claude đề xuất:** có ghi lịch sử; quản lý và chủ được làm, lễ tân làm được thao tác thường.
    - **Chủ khách sạn trả lời:** ____________________

16. Nhận khách vãng lai xong, lễ tân có muốn thu tiền ngay ở bước đó không? Hiện lệnh nhận khách chưa trả về mã đơn nên chưa làm được.
    - **Claude đề xuất:** có, và sẽ làm khi lệnh nhận khách trả về mã đơn. Cần máy chủ đổi, nên giữ Opus.
    - **Chủ khách sạn trả lời:** ____________________

17. Chuông và thông báo đẩy: máy nào của lễ tân cần bật? Nếu máy không nhận được thông báo quá bao lâu thì nên nhắc?
    - **Claude đề xuất:** máy để quầy phải bật chuông và thông báo. Nếu quá 5 phút không nhận được thông báo thì hiện nhắc trên màn chính.
    - **Chủ khách sạn trả lời:** ____________________

**E. Riêng tư và lưu trú**

18. Khi bật ẩn danh, lễ tân có được thấy tên khách không? Tài liệu hiện ghi: chỉ thấy biệt danh, mã đơn, mã check-in.
    - **Claude đề xuất:** giữ như tài liệu: chỉ biệt danh, mã đơn, mã check-in. Riêng lễ tân vẫn nhập và xem hồ sơ lưu trú của khách đang ở.
    - **Chủ khách sạn trả lời:** ____________________

19. Hồ sơ lưu trú (giấy tờ khách khai) giữ bao lâu? Ai được xoá hồ sơ nhập nhầm?
    - **Claude đề xuất:** chưa có thời hạn, cần quy định của cơ quan có thẩm quyền về lưu trú. Tạm thời chỉ chủ được xoá.
    - **Chủ khách sạn trả lời:** ____________________
