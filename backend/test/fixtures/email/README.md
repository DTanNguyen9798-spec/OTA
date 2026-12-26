# Mẫu email đơn kênh

Dựng lại ngày 26/12/2026 từ thư thật chủ dự án đưa (chủ dự án xác nhận là thư thật). Đã thay tên khách, email, số điện thoại, mã đơn, tên khách sạn bằng giá trị giả; đã bỏ liên kết, style và phần chân thư. Giữ nhãn, thứ tự thẻ, ngày giờ và số tiền.

- Là bản **chuyển tiếp tay** qua Gmail: không dùng để thử kiểm người gửi, DKIM.
- Thư thật có cả `text/plain` và HTML, `readableEmail` ưu tiên `text/plain`. Mẫu tên thường chỉ có HTML, mẫu `*-chu-thuan` chỉ có `text/plain` theo đúng bố cục thật. Đổi bộ tách thì thử cả hai.
- `g2j-moi-theo-gio`: đơn mới theo giờ, người gửi `info.mail@go2joy.vn`.
- `ezcloud-moi-agoda`, `ezcloud-moi-ctrip-2-phong`: đơn mới theo ngày, người gửi `no-reply@ezcloud.vn`. Thư cTrip có 2 phòng, 2 đêm, giá theo từng phòng từng đêm.
- Chưa có mẫu huỷ, đổi giờ.
