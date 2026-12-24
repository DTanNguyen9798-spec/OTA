# Sổ việc đã làm

Mỗi PR một dòng, mới nhất ở cuối (`LUAT.md` mục 6). Không ghi tên, số điện thoại khách, khoá hay mật khẩu.

- 24/12 (máy) | PR 311, 313 | Ghi 11 câu chủ dự án chốt | tự quyết: không | chỉ tài liệu
- 24/12 (máy) | PR 321 | Giá riêng theo khung giờ, thứ, ngày lễ cho app Khách | tự quyết: chỉ áp cho giá app Khách, Chủ/Quản lý tự khai ngày lễ | test, e2e đạt; đã thử trên web với máy chủ dev: thứ Năm 250.000đ, thứ Sáu 200.000đ
- 24/12 (máy) | PR 322 | Nhắc lễ tân đóng kênh khi hạng sắp hết | tự quyết: khoá tạm phòng và số mở bán không trừ | test, e2e đạt; đã thử trên web, lời nhắc hiện đúng
- 24/12 (máy) | chưa làm được | Thử app trên giả lập Android | ổ C chỉ còn khoảng 7 GB, giả lập cần 12 GB
- 24/12 (máy) | PR bản xem thử | Bản web xem thử app Khách và app Lễ tân, không cần máy chủ (`lib/main_demo.dart` ở mỗi app); kết quả nghiên cứu giao diện vào `docs/thiet-ke-giao-dien.md` mục 5 | tự quyết: tên khách và mã đơn thật không đưa vào repo | app Khách 170 test, app Đối tác 601 test đạt; giao diện mới chưa làm
- 24/12 11h (cloud) | PR G10 | So nghiệp vụ PMS với code; thêm G11, G12 vào hàng chờ; sửa dòng trạng thái thiết kế nhận đơn email | tự quyết: thư gốc ghi nhật ký mỗi lần xem | chỉ tài liệu; backend trên main: lint, build, 1413 test, 842 e2e đạt
- 24/12 11h (cloud) | PR revert G1 dở | PR 332 (tài liệu) lỡ kéo theo code giao diện app Khách đang làm dở do commit -a; đã trả apps/customer_app về đúng trước PR 332 | tự quyết: không | cây apps/customer_app giống hệt commit 3fe9f6e
- 24/12 11h (cloud) | PR G1 | Phần nền giao diện app Khách (màu, cỡ chữ, nút, thẻ, hiệu ứng) | tự quyết: nền xanh bản tối #264A3B, màu hổ phách cho sắp hết | analyze sạch, 176 test đạt; backend 1422 test, 844 e2e đạt; chưa thử máy thật, chưa chụp màn hình; còn chữ cỡ 12 ở lib/screens (làm ở G2-G4)
- 24/12 11h (cloud) | PR G8 | Web quản trị: thanh bên có chữ, ô tìm, trạng thái rỗng/lỗi/thử lại | tự quyết: đăng xuất và tắt người gửi kênh hệ thống nay hỏi lại | analyze sạch, 157 test, build web đạt; chưa mở trên trình duyệt thật
- 24/12 11h (cloud) | PR G5 | App Đối tác: menu có chữ theo nhóm (thanh bên/ngăn kéo), giữ nguyên quyền; chỉ phần thân vẽ lại mỗi giây | tự quyết: có đơn mới thì tự đóng ngăn kéo | analyze sạch, 617 test đạt; review Opus không lỗi chặn; chưa thử máy thật, chưa chụp màn hình
- 24/12 11h (cloud) | PR G2-G4 | App Khách: trang chủ, chọn giờ, chi tiết khách sạn (nút giữ chỗ dính đáy, chạm thẻ để chọn hạng), giữ chỗ, đơn của tôi | tự quyết: hạng đã chọn mà hết thì không tự đổi hạng; mã check-in hiện ở danh sách đơn sắp tới | analyze sạch, 192 test đạt; review Opus, đã sửa 2 góp ý; chưa thử máy thật, chưa chụp màn hình
- 24/12 11h (cloud) | PR G6, G7, G11, G12 | App Đối tác: sơ đồ phòng (lọc, giờ ra, cỡ ô), lịch giờ, danh sách đơn; chi tiết đơn một nút chính + menu; màn tiền canh số; màn thêm hạng/phòng; Chủ đọc thư gốc | tự quyết: ẩn danh bật thì không đọc thư gốc; đơn mới ghim đầu danh sách | analyze sạch, 647 test app; backend 1423 test, 850 e2e; review không lỗi chặn; chưa thử máy thật, chưa chụp màn hình; thư base64 chưa giải mã
- 24/12 11h (cloud) | PR G9 (web quản trị) | Ô tìm không mất con trỏ, khoá nút đăng xuất khi đang gửi, giữ cảnh báo khi tải lại lỗi, danh sách khách sạn dựng lười, giảm chuyển động | tự quyết: không | analyze sạch, 162 test, build web đạt; review không lỗi chặn
- 24/12 11h (cloud) | PR G9 (app Khách) | Chặn bấm đúp, danh sách dựng lười, chỉ thẻ đếm ngược vẽ lại, giữ danh sách khi tải lại lỗi, thời hạn đọc mã máy | tự quyết: không | analyze sạch, 199 test; review Opus không lỗi chặn
