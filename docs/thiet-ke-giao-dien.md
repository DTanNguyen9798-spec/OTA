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
- Thanh trên màn chính đang có khoảng 13 biểu tượng không chữ. Gom thành menu có chữ theo nhóm: **Vận hành** (phòng, đơn, theo giờ, khách cũ, khai lưu trú), **Tiền** (duyệt, đối soát, khoá kỳ, báo cáo kênh), **Bán phòng** (giá, giá riêng, số mở bán, thư kênh), **Quản lý** (nhân viên, cài đặt, nhật ký). Màn rộng dùng thanh bên, màn hẹp dùng ngăn kéo. Quyền xem từng mục giữ nguyên như hiện nay.
- Đơn mới và nút "Nhận đơn" luôn ở trên cùng, không bị lời nhắc khác đẩy xuống. Nhận đơn vẫn một chạm.
- Sơ đồ phòng: thêm lọc theo tầng, hạng, trạng thái; ô hiện giờ ra và thời gian còn lại; cỡ ô chọn được (gọn/vừa).
- Số tiền canh phải, chữ số đều cột (`FontFeature.tabularFigures`).

## 3. Web quản trị
Cùng khung với app Đối tác: thanh bên có chữ, bảng có tìm kiếm, trạng thái rỗng/lỗi rõ ràng, hỏi lại trước thao tác khó hoàn tác.

## 4. Hiệu ứng và độ mượt (bắt buộc)
- Chạm: 100–120 ms. Đổi trạng thái: 150–200 ms. Chuyển màn, mở bảng: 220–300 ms. Dùng `easeOutCubic` khi vào, nhanh hơn khi ra. Không có hiệu ứng lặp vô hạn ngoài khung xương lúc tải.
- Chỉ động `transform` và `opacity`. Dùng `FadeTransition` thay cho `Opacity` trong builder. Không `BackdropFilter`, không bóng lớn trong danh sách cuộn. `ShaderMask` của khung xương phải dừng ngay khi có dữ liệu.
- Danh sách dài dùng `ListView.builder`/`SliverList`; ảnh đặt `cacheWidth`; phần đếm giờ bọc `RepaintBoundary` và chỉ vẽ lại chính nó.
- Tôn trọng "giảm chuyển động" (`reduceMotion`) ở **cả ba** app.
- Không treo: mọi lời gọi mạng có thời hạn, có trạng thái đang tải, lỗi kèm "Thử lại"; bấm hai lần không gửi hai lần; tải lại không xoá dữ liệu đang hiện.
- Hiệu ứng không được làm chậm việc nhận đơn, giữ chỗ hay thu tiền.

## 5. Kết quả nghiên cứu OTA và PMS
Đang bổ sung. Chưa có thì làm theo phần 1–4.

## 6. Cách làm trên cloud
- Mỗi việc ở "Sẵn sàng" của `docs/cloud/hang-cho.md` là một PR. Làm phần nền (theme, hiệu ứng) của từng app trước, rồi chạy song song các màn không chung file.
- **Chỉ đổi cách trình bày.** Không đổi API, luồng giữ chỗ, tính tiền, phân quyền, ẩn danh. Cần đổi thì tách PR riêng theo luật vùng cấm.
- Test cũ phải đạt. Chỉ sửa test khi câu chữ hoặc bố cục cố ý đổi. Thêm test: màn rộng 320 và phóng chữ 1,3 không tràn; bật giảm chuyển động không còn hiệu ứng; bấm hai lần chỉ gửi một.
- Chụp màn hình trước và sau (bản web dựng tạm nếu chạy được) đính vào PR để chủ dự án xem.
- Cloud không có giả lập Android: ghi "chưa thử máy thật", không ghi "đã mượt" khi chưa đo.
- Không chép ảnh, logo, câu chữ, biểu tượng riêng của trang khác.
