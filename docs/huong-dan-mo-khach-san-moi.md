# Mở một khách sạn mới (từ đầu tới lúc khách đặt được)

Làm đúng thứ tự: gán khu vực là bước **cuối**, vì gán xong là khách thấy và đặt được ngay. Lệnh chạy bằng PowerShell trong thư mục `backend` trên máy chủ.

## 1. Quản trị hệ thống tạo khách sạn

1. Tạo khách sạn và tài khoản Chủ. Mã khách sạn 2–16 chữ không dấu hoặc số, bắt đầu bằng chữ, không đổi được sau này:
   ```
   npm.cmd run hotel:create <mã khách sạn> "<tên>"
   npm.cmd run staff:owner <mã khách sạn> <mã nhân viên> "<tên Chủ>"
   ```
   Lệnh thứ hai in mật khẩu tạm **một lần**. Đưa tận tay Chủ, không gửi vào nhóm chat.
2. Vào web quản trị (`npm.cmd run platform:admin grant <mã> "<tên>"` để lấy token 12 giờ, không đưa token cho ai):
   - **Khu vực:** thêm khu vực của khách sạn nếu chưa có, đặt toạ độ tâm. App Khách chỉ hiện khoảng cách khi cả khu vực và khách sạn đều có toạ độ.
   - **Khách sạn:** nhập địa chỉ, toạ độ và số điện thoại công khai. Thiếu cả địa chỉ lẫn toạ độ thì app Khách không có chỉ đường; thiếu số điện thoại thì không có nút "Gọi khách sạn".

## 2. Chủ khai phòng và giá (app Đối tác)

1. Đăng nhập bằng mã khách sạn, mã nhân viên, mật khẩu tạm; app bắt đổi mật khẩu mới (ít nhất 8 ký tự).
2. **Hạng phòng và phòng:** thêm hạng, rồi thêm phòng vào từng hạng. Kiểm kỹ mã hạng: sửa được tên, không sửa được mã.
3. **Bảng giá phòng:** nhập giá cho **mọi** hạng, và giá riêng cho cuối tuần, ngày lễ nếu có. Hạng chưa có giá vẫn nhận đơn, khách chỉ thấy "Chưa có giá".
4. **Cài đặt khách sạn:** số giờ tối đa, đặt trước mấy ngày, phút dọn phòng, và nút ẩn danh (mặc định bật).
5. **Nhân viên:** tạo tài khoản riêng cho từng lễ tân, không dùng chung.

## 3. Chuẩn bị quầy

1. Lễ tân đăng nhập trên máy quầy, chạm vào màn hình một lần để bật chuông. Kiểm loa máy đang bật.
2. Lễ tân đọc `docs/dao-tao-le-tan.md`. **Không** tập thu tiền, nhận khách hay kết ca giả trên tài khoản thật: khoản tiền và phiếu kết ca đã ghi thì không xoá được, và lượt giả nằm lại trong báo cáo và mục khai lưu trú.
3. Quầy nhập **số phòng mở bán** hôm nay (menu "Khoá phòng, số mở bán"). Chưa nhập thì app Khách bán mọi phòng còn trống, kể cả phòng quầy định bán qua kênh khác. Làm trước khi gán khu vực.

## 4. Mở bán

1. Chủ vào **Cài đặt khách sạn**, phần khu vực: chọn khu vực rồi **Lưu khu vực**. Khách sạn hiện trên app Khách ngay.
2. Dùng một điện thoại khác đặt thử một đơn trên app Khách. Máy quầy phải reo trong vài giây; bấm **Nhận đơn**, rồi huỷ đơn thử ngay trên điện thoại đó. Đơn này còn trong báo cáo ngày là một đơn khách huỷ.

Muốn tạm rút khỏi app Khách: **Gỡ khu vực**. Đơn đã đặt vẫn giữ nguyên.

## Không thấy khách sạn trên app Khách?

Kiểm lần lượt: đã gán khu vực chưa; có ít nhất một phòng đang hoạt động không; có ít nhất một tài khoản Chủ, Quản lý hoặc Lễ tân chưa bị khoá không.
