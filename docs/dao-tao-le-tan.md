# Đào tạo lễ tân (bản ngắn)

Tài liệu cho lễ tân dùng app Lễ tân. Quy tắc gốc nằm ở `docs/nghiep-vu-khach-san.md` (mục 2, 3, 5, 8, 11). Ví dụ dưới đây là giả ("Khách A", đơn "ABC234"), không phải khách thật.

Nguyên tắc chung: không đọc to hay gửi tên, số điện thoại, giấy tờ khách qua tin nhắn nhóm. Mọi thao tác nhạy cảm đều có nhật ký ai làm.

**Tìm nút ở đâu:** trong chi tiết đơn, chỉ các việc chính hiện thẳng (Nhận đơn, Xác nhận đơn, Check-in, Trả phòng, Khách đã ở xong, Bổ sung mã, Huỷ đơn). Việc khác nằm trong nút **⋯**:
- **⋯ ở đầu đơn:** Giá và khoản thu, Đánh dấu không hoàn tiền, Ghi / Sửa bên huỷ.
- **⋯ ở từng phòng:** Hồ sơ lưu trú, Xếp phòng / Đổi phòng, Thêm giờ, Sửa giờ, Chuyển phòng, Không đến.
Việc nào chưa làm được lúc đó thì không hiện hoặc bị mờ.

## 1. Nhận đơn trong 60 giây
- Đơn mới từ app Khách làm app **reo**. Bấm **Nhận đơn** để báo "đã có người thấy đơn".
- Nhận đơn **không** đổi gì với đơn: phòng vẫn giữ, đơn không tự huỷ. Nó chỉ báo cho hệ thống là đã có người xem.
- Quá **60 giây** chưa ai nhận thì hệ thống gửi tin nhắn dự phòng (SMS/Zalo; hiện chưa bật). Vậy nên thấy reo thì nhận ngay.
- Màn chính báo **Chuông đang tắt** thì chạm vào màn hình một lần để bật, không thì đơn mới không kêu.
- Hai người cùng bấm thì không sao: người bấm sau vẫn được, hệ thống tính người bấm trước.
- Xếp phòng, nhận phòng hoặc chốt không đến cũng tự tính là đã nhận.
- Đơn do lễ tân nhập tay và khách tại quầy thì không cần nhận.
- Đơn nhận sau 60 giây được ghi theo mã nhân viên. Chủ và Quản lý xem theo tháng ở Cài đặt khách sạn. Đơn huỷ không tính.

## 2. Nhập đơn kênh
Dùng khi có đơn từ Zalo, G2J, EZCloud (Agoda, Booking, Trip...) mà hệ thống chưa tự kéo về.
1. Bấm **Nhập đơn kênh**, chọn kênh, loại khách (giờ / qua đêm / theo ngày), giờ vào, số giờ hoặc số đêm, hạng phòng, biệt danh.
2. Kênh có cấp mã đơn (G2J, EZ) thì nhập mã đơn của kênh. Quên thì bổ sung sau ở chi tiết đơn (nút "Bổ sung mã"). Mã đã có thì không sửa được. Trùng mã thì app báo lỗi.
3. Một đơn nhiều phòng: bấm thêm phòng theo hạng (tối đa 20 phòng/đơn, không quá số còn trống). Các phòng dùng chung giờ và loại khách.
4. Bấm **Lưu đơn**. Không bấm hai lần; nút tự khoá khi đang gửi.
- Nhập muộn: giờ vào đã qua mà giờ ra chưa tới thì app **cảnh báo**, vẫn lưu được. Khách qua đêm vào từ tối hôm qua thì chọn lại ngày hôm qua. Giờ ra đã qua thì không lưu được. Qua đêm hoặc theo ngày mà giờ ra cách giờ vào dưới 6 giờ thì app **cảnh báo** (không chặn), kiểm lại cho chắc.
- Mất mạng giữa chừng: **mở danh sách đơn xem đã có chưa** trước khi nhập lại, vì quầy khác có thể vừa nhập. Chỗ giữ thừa tự hết hạn sau 10 phút.
- Đơn kênh còn đang giữ chỗ (nhập dở, bị ngắt): mở đơn trong danh sách, bấm **Xác nhận đơn** trong 10 phút, không thì đơn tự hết hạn.
- "Bỏ đơn" chỉ dùng được khi đơn còn đang giữ chỗ. Đơn đã xác nhận muốn bỏ thì huỷ trong danh sách.
- Huỷ đơn kênh đã xác nhận: app hỏi **Khách huỷ** hay **Khách sạn huỷ**. Chọn đúng, vì khách sạn huỷ thì kênh không còn nợ tiền đơn đó. Chọn nhầm thì bấm **Sửa bên huỷ** ở chi tiết đơn.
- Ô **Không hoàn tiền** (đơn khách huỷ nhưng vẫn tính tiền): Chủ, Quản lý và Lễ tân đánh dấu được, nhưng chỉ với kênh Chủ đang bật.

## 2a. Cần xem tay (thư từ kênh)
Màn **Cần xem tay** trên app Đối tác. Chỉ Chủ và người được cấp quyền duyệt đơn kênh thấy và dùng được.
- Danh sách thư kênh chưa tạo được đơn, kèm lý do và giờ nhận. Lọc **Cần xem** / **Đã xử lý**. Nếu báo "còn thư khác chưa hiện" thì xử lý bớt rồi tải lại.
- Tìm thư gốc: mỗi thư có dòng "Tìm trong Gmail của khách sạn: rfc822msgid:...". Chỉ chép phần từ `rfc822msgid:` trở đi, dán vào ô tìm của Gmail **của khách sạn** (hộp nhận thư kênh). Không dùng và không cấp mật khẩu hộp thư hệ thống: hộp đó có thư của mọi khách sạn. Đối chiếu với tên người gửi trên thư. Chủ có thêm nút **Đọc thư gốc** ngay trong app (mỗi lần mở có ghi nhật ký; đang bật ẩn danh thì không đọc được).
- Nhập đơn: bấm biểu tượng **Nhập đơn kênh** trên thanh đầu của màn này, form mở trống. Điền tay theo mục 2 ở trên.
- Bấm **Đã xử lý** rồi xác nhận: thư rời khỏi hàng. Việc này không tạo hay sửa đơn, nên nhập đơn trước nếu cần.

## 3. Check-in bằng mã
- Đơn từ app Khách có **mã check-in 6 chữ số** (khác mã đơn 6 ký tự). Khách đọc mã, lễ tân tìm đơn theo mã.
- Đơn đã huỷ không hiện mã và không tìm được bằng mã check-in.
- Các bước: xếp phòng (app gợi ý phòng, lễ tân tự chọn) → **Check-in** → nhập hồ sơ khai lưu trú từng người ở (xem mục 8).
- Khách chưa tới: được chốt **Không đến** từ giờ hẹn, phòng nhả ngay. Khách đến muộn vẫn nhận được nếu phòng còn trống và chưa hết giờ đặt. Hết giờ đặt mới đến thì chốt không đến rồi tạo lượt mới.
- Khách tới không đặt trước: chạm ô phòng trống trên sơ đồ, mở hộp **Khách vãng lai**, điền rồi bấm **Nhận phòng** (tạo đơn và nhận phòng một lần). Ô phòng đang báo đơn mới thì bấm **Vãng lai** trong ô.

## 4. Gia hạn
- Khách **theo giờ** đang ở: bấm **Thêm giờ**, mỗi lần thêm 1 giờ (đã quá giờ thì thêm đủ số giờ để vượt giờ hiện tại).
- Khách **qua đêm** hoặc **theo ngày**: không có nút Thêm giờ. Bấm **Sửa giờ**, chọn giờ ra mới và ghi lý do.
- Nếu phòng đó đã xếp cho khách sau, hoặc hạng hết phòng, app báo lỗi như hết phòng. Khi đó báo khách, không tự ép.
- Tiền gia hạn: thu tại quầy rồi ghi thu loại "thu thêm" (mục 6). Kênh không có thao tác gia hạn; khách đặt thêm qua app là đơn mới.

## 5. Trả phòng
- Bấm **Trả phòng** khi khách trả phòng. **Không bấm sớm hay quên bấm**: khách quá giờ mà chưa bấm thì phòng bị coi là còn bận và app báo hết phòng sớm hơn thực tế.
- Trả phòng, huỷ và chốt không đến luôn bấm được, không bị chặn.
- Danh sách "chưa chốt" là đơn đã hết giờ mà chưa nhận hoặc chưa trả phòng. Dọn danh sách này mỗi ca.
- Khách đã ở xong mà quầy **quên bấm Check-in**, nay đã qua giờ ra: báo Chủ hoặc Quản lý mở đơn, bấm **Khách đã ở xong**, chọn phòng khách đã ở và ghi lý do. **Đừng chốt không đến**: chốt rồi thì không dùng được nút này.
- Khách chuyển phòng giữa chừng: dùng **Chuyển phòng**, không trả rồi nhận lại.

## 5a. Dọn phòng
- Trả phòng hoặc chuyển phòng xong, phòng cũ hiện **Chưa dọn** cho tới khi bấm **Đã dọn xong** (Chủ, Quản lý, Lễ tân). Dọn xong mới bấm. Sơ đồ theo giờ: chạm chữ **Chưa dọn** hoặc **Dọn gấp** dưới mã phòng.
- **Chưa dọn chỉ là lời nhắc**: hết giờ dọn thì app vẫn cho nhận, xếp khách vào phòng đó. Nhìn kỹ trước khi giao phòng.
- **Dọn gấp** (viền đỏ): khách kế tiếp đang chờ mà phòng chưa dọn, hoặc khách trước trả muộn không còn đủ giờ dọn. Báo dọn ngay rồi bấm **Đã dọn xong**.
- **Giữ giờ dọn**: còn trong phút dọn khách sạn đã cài, app Khách chưa bán lại. Bấm **Đã dọn xong** sớm cũng không nhả số phút còn lại.

## 6. Ghi thu
- Mở chi tiết đơn → **Giá và khoản thu** → **Ghi khoản thu**. Chọn loại: **tiền phòng** hoặc **thu thêm**; hình thức: **tiền mặt** hoặc **chuyển khoản**; số tiền (đồng).
- Bấm nhầm thì dùng **Hoàn/sửa**, không xoá. Không hoàn quá số đã thu.
- Lễ tân ghi được khoản thu. Sửa **giá đơn** sau khi đã có tiền hoặc đã huỷ thì phải nhờ Quản lý hoặc Chủ.
- Đơn đang giữ chỗ (chưa xác nhận) chưa ghi thu được.
- App báo **kỳ đối soát đã qua** khi sửa giá, tiền hoặc giờ của đơn cũ: đọc lại cho đúng đơn, đúng số rồi mới xác nhận.
- App báo **kỳ đã khoá**: lễ tân không sửa được. Báo Chủ, chỉ Chủ mở khoá.
- Khoản chuyển khoản vào hàng chờ duyệt (mục 7), trừ khi khách đã check-in trước khi thanh toán.

## 6a. Đơn không hoàn tiền
- Khách huỷ nhưng vẫn phải trả tiền: mở đơn, bấm **Đánh dấu không hoàn tiền**. Đánh nhầm thì bấm **Bỏ đánh dấu không hoàn tiền**.
- Lễ tân, Quản lý và Chủ đều làm được. Mọi lần bật hoặc tắt đều được ghi lịch sử, ai làm và lúc nào.
- Chỉ áp cho kênh Chủ đã bật ở app Đối tác, mục Cài đặt khách sạn. Đơn app Khách và khách vãng lai không có ô này.
- Sửa đơn thuộc **kỳ đối soát đã qua**: app cảnh báo, đọc lại rồi xác nhận; việc vẫn được ghi lịch sử. Nếu kỳ đã khoá thì không sửa được, báo Chủ.

## 6b. Kết ca
Mục **Kết ca** trong nhóm Tiền (Chủ, Quản lý, Lễ tân). Khách sạn chỉ có một két đang mở: tiền mặt mọi người ghi (thu, hoàn, sửa bớt) đều vào két đó, chuyển khoản không tính.
- **Chi từ két:** lấy tiền lúc nào thì bấm **Ghi khoản chi** lúc đó, nhập số tiền và lý do (không ghi tên, số điện thoại khách). Ghi nhầm thì bấm nút **Huỷ khoản chi ghi nhầm** khi ca chưa kết; dòng vẫn hiện, không tính vào chi.
- **Kết ca:** đếm tiền trong két, nhập **Tiền đầu ca** và **Tiền đếm được**, xem thừa/thiếu rồi bấm **Kết ca** và xác nhận. Tiền phải có = đầu ca + thu vào − hoàn/sửa bớt − khoản chi.
- **Ghi chú thừa/thiếu** (không bắt buộc): tiền lệch thì ghi ngắn lý do trước khi kết, vd. "thối nhầm". Không ghi tên, số điện thoại khách. Kết rồi không sửa được ghi chú.
- **Kết rồi không sửa được**, nên đếm kỹ trước. Khoản ghi sau đó vào ca mới.
- App báo số trong két đã đổi: xem lại số mới rồi kết lại. Mất mạng, app hiện nút **Gửi lại** thì bấm nút đó, đừng nhập lại.
- Xem lại **Phiếu kết ca** cũ: chỉ Chủ, Quản lý. Mở phiếu thấy ghi chú, khoản chi và từng khoản tiền mặt của ca kèm mã đơn.

## 7. Duyệt chuyển khoản
- **Chỉ Chủ duyệt**, hoặc người Chủ cấp quyền riêng. Lễ tân không có quyền thì chỉ ghi thu, không duyệt.
- Người duyệt nhập **số thực nhận** (hoặc bấm **Đủ tiền**), app tự ra kết quả: Đã khớp / Lệch tiền / Chưa thấy tiền. Không nhận tiền thì tích ô **Không nhận tiền – Đã hủy booking**. Tích các khoản cần duyệt (nhiều khoản một lần được) rồi bấm **Duyệt**.
- Hoàn/sửa bớt chọn chuyển khoản trên khoản đã duyệt thì về Chờ duyệt lại; chọn tiền mặt, hoặc sửa giá, thì không.
- Việc của lễ tân: ghi đúng số tiền khách chuyển để Chủ đối chiếu với tài khoản.

## 8. Ẩn danh
- Khách sạn có công tắc **ẩn danh** trong Cài đặt; app Khách có công tắc riêng do quản trị hệ thống giữ. Hai công tắc độc lập. Mặc định cả hai **bật**.
- Bật: lễ tân chỉ thấy **mã đơn, mã check-in, biệt danh**. Chỉ khi cả hai tắt mới thấy họ tên đầy đủ (đơn từ app Khách). Đơn kênh khác và đơn tại quầy chỉ theo công tắc của khách sạn.
- Công tắc khách sạn: Chủ và Quản lý đổi được; tắt phải xác nhận. Mọi lần đổi có nhật ký.
- Tên hiển thị: có biệt danh thì dùng biệt danh, không có thì họ tên.
- Hồ sơ khai lưu trú (họ tên, giấy tờ...) nhập lúc check-in, mỗi lần xem đầy đủ đều ghi nhật ký. Lễ tân xem được hồ sơ khách **đang ở**, không xem được khách cũ. Tra khách cũ chỉ Chủ và Quản lý.
- Không chụp ảnh, không gửi giấy tờ qua Zalo cá nhân; không ghi tên, số điện thoại vào ghi chú hay tin nhắn.

## 9. Đăng nhập
- Mỗi lần đăng nhập dùng được 12 giờ. App nhắc từ 30 phút cuối: lúc rảnh thì bấm **Đăng nhập lại**. Để hết phiên thì app reo ở màn đăng nhập tới khi có người chạm; **chưa đăng nhập thì đơn mới không kêu**, nên đăng nhập ngay.
- Sai mật khẩu 5 lần thì tài khoản đó phải chờ 15 phút trên mọi máy chung mạng. Đừng gõ thử liên tục; quên mật khẩu thì nhờ Chủ hoặc Quản lý đặt lại.
- Hết ca bấm **Đăng xuất** để ca sau vào bằng mã của mình.
- Không dùng chung tài khoản: nhật ký và thống kê nhận đơn ghi theo mã nhân viên.
- Chủ đổi vai trò hoặc cấp quyền duyệt có thể phải đặt lại mật khẩu. Nhận mật khẩu tạm trực tiếp từ Chủ rồi đổi ngay.

## 10. Khoá phòng, số mở bán, sơ đồ, Đánh dấu đã khai
- **Bán trên app** (chỉ hiện với người có quyền; màn hẹp là nút trên thanh đầu, màn rộng là mục "Khoá phòng, số mở bán" ở thanh bên): khoá tạm từng phòng, và nhập số phòng mở bán cho từng hạng. Chỉ ảnh hưởng đơn mới từ app Khách. Quầy và kênh vẫn xếp khách được.
- Chưa nhập số mở bán hôm nay thì app nhắc trên màn chính tới khi nhập xong.
- **Sơ đồ phòng**: chạm ô trống để nhận khách vãng lai, chạm ô có khách để mở đơn đang ở; ô có đơn mới thì mở đơn mới.
- **Sơ đồ phòng theo giờ**: không kéo thả và không đổi giờ (muốn đổi giờ thì dùng đơn đó). Chạm ô trống ở giờ hiện tại để nhận khách vãng lai, ở giờ sau để nhập đơn kênh; **đơn kênh chỉ điền sẵn giờ và hạng, không giữ đúng phòng vừa chạm**.
- **Khai lưu trú** (mục trong menu): danh sách khách chưa đánh dấu đã khai. Lễ tân chỉ thấy khách đang ở, nên khai xong **trước khi trả phòng**; khách đã trả mà sót thì nhờ Chủ hoặc Quản lý.
- **Bảng giá phòng** (mục trong menu): xem giá để báo khách. Lễ tân chỉ xem, Chủ và Quản lý sửa.
- Khai lưu trú: khai ở nơi khác (quầy, cổng khai), rồi bấm **Đánh dấu đã khai** trong hồ sơ lưu trú của lượt. App không gửi gì đi, nên chỉ bấm **Đánh dấu đã khai** khi đã khai xong thật.
- **Ngừng phòng** (hỏng, sửa dài ngày; chỉ Chủ, Quản lý): "Hạng phòng và phòng" → chạm vào phòng → tắt "Đang hoạt động" → **Lưu**; bật lại công tắc rồi Lưu để dùng tiếp. Khác khoá tạm: phòng ngừng không xếp khách được. Phòng đang có khách, đã xếp cho đơn, hoặc còn đơn cần đến thì app không cho ngừng.
- **Sửa mã phòng, đổi hạng** (nhập sai; chỉ Chủ, Quản lý): cũng trong hộp thoại đó. Mã không được trùng phòng khác (kể cả phòng đang ngừng). Hạng chỉ đổi được khi phòng chưa từng có lượt ở, không đang khoá bán và hạng cũ còn đủ phòng cho đơn; phòng đã dùng thì ngừng phòng đó và thêm phòng mới ở hạng kia.

## 11. Lời nhắc trên màn chính
- **Sắp hết giờ:** phòng còn từ 15 phút trở xuống. Chạm vào để mở đơn, hỏi khách trả phòng hay ở thêm. App không gửi tin cho khách.
- **Cần đóng kênh:** một hạng còn ít phòng tới ngưỡng Chủ, Quản lý đã đặt (xét 24 giờ tới). App **không tự đóng**: bấm vào lời nhắc xem hạng và kênh, rồi vào trang của từng kênh đóng tay. Không có chuông, nhớ để ý.
- **Full Day:** đơn theo ngày đã lấp hết một hạng trong ngày đó, trong khi vẫn còn đơn giờ hoặc đêm. App chỉ nhắc, không chặn đặt: kiểm trước khi nhận thêm đơn cho hạng và ngày đó.

## Chưa chốt
Chưa quyết, **không tự áp dụng**; hỏi Chủ hoặc Quản lý khi gặp:
1. **Phụ thu quá giờ**, **tiền gia hạn**, giá khi chuyển phòng hoặc dời giờ: chưa có quy tắc, lễ tân tự thoả thuận và ghi thu thực tế. Giá riêng cuối tuần/lễ (Bảng giá > Giá riêng) do Chủ, Quản lý khai và chỉ áp cho khách đặt qua app Khách.
2. **Quyền ghi thu** (Chủ, Quản lý, Lễ tân) và **thu thêm có tính hoa hồng kênh không**: do lập trình tự chọn, chưa hỏi chủ dự án / chờ xác nhận.
3. **Đơn trả trước thông thường khách không đến**: có tính công nợ, và huỷ sau hạn miễn phí thu bao nhiêu, chưa chốt (đơn nằm ở trạng thái cần xem lại).
4. **Thời hạn lưu hồ sơ giấy tờ khách và xoá theo thời hạn:** chưa chốt. Xoá hồ sơ nhập nhầm đã có, chỉ Chủ được xoá (nghiep-vu mục 5).
5. **Mẫu email huỷ / đổi giờ của từng kênh** và việc kéo đơn kênh tự động: chưa có, lễ tân vẫn nhập tay.
