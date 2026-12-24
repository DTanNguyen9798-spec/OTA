# Ý tưởng sản phẩm (chưa chốt)

Danh sách ý tưởng **chưa vào thứ tự làm** (`docs/nghiep-vu-khach-san.md` mục 9). Chủ dự án chốt việc nào thì chuyển việc đó sang mục 9 và đánh dấu ở đây. Không tự làm việc nào khi chưa chốt.

Nguồn: so sánh với HANZ (hanz.com.vn, phần mềm PMS và channel manager cho khách sạn nhỏ ở Việt Nam), đọc ngày 19/12/2026. HANZ bán phòng **đêm** qua nhiều OTA. Mình bán phòng **giờ**, kênh chính là G2J và ezCloud, nên chỉ lấy những gì hợp với phòng giờ.

## 1. Giá phút chót và giá theo mức lấp đầy — **chờ họp, chưa làm**

HANZ có "Hyper Local Pulse", thực ra là quy tắc cố định chứ không phải AI:
- Bán càng nhiều phòng thì giá càng tăng: phòng 1–5 giá 100%, 6–10 giá 105%, 11–15 giá 107%, từ phòng 16 giá 110%.
- Càng về cuối ngày thì giá càng giảm: 100% → 90% → 80% → 70%.
- HANZ tự công bố doanh thu tăng 19%, công suất phòng tăng 13,4%.

Với phòng giờ, block 30 phút trống mà không bán thì mất hẳn, nên cách này hợp hơn phòng đêm. Nếu làm thì cần:
- [ ] Quy tắc theo hạng phòng, có **ngày hiệu lực** (giống `channel_terms`), không viết cứng.
- [ ] **Giá sàn và giá trần** cho từng hạng. HANZ không có.
- [ ] Nút tắt tay cho chủ.
- [ ] Chụp lại giá lúc giữ chỗ (đã có `quoted_price_vnd`).
- [ ] Trước mắt chỉ áp cho kênh `direct` (app Khách), vì giá trên G2J và ezCloud không do mình điều khiển.

Câu hỏi khi họp:
- Giảm giá theo giờ trong ngày hay theo số phút còn lại tới block?
- Mức giảm sâu nhất là bao nhiêu?
- Có tăng giá khi gần hết phòng không?

## 2. Ngưỡng đóng kênh

HANZ khuyên đặt "ngưỡng đóng OTA" từ 1 trở lên, tức là giữ phòng cuối cho quầy.
- [x] (chốt và làm 24/12/2026, xem nghiep-vu-khach-san.md mục 11) Mỗi kênh có ô "còn ≤ X phòng thì báo lễ tân đóng kênh". Hiện phải đóng G2J và ezCloud bằng tay, nên làm phần báo trước.
- Liên quan việc "số phòng mở bán theo mốc", đã làm 19/12 (docs/nghiep-vu-khach-san.md mục 9).

## 3. Xếp một đơn vào phòng lệch nhau

HANZ có tuỳ chọn tách đơn sang 2 phòng khi không phòng nào trống liền mạch (phòng 102 ngày 1–2, phòng 101 ngày 3–5). Tắt tuỳ chọn này thì đơn bị xếp trùng phòng.
- [ ] Khi làm sơ đồ phòng theo giờ, chốt cách xử lý khi tồn theo hạng còn đủ nhưng không phòng nào trống liền cả khung: báo lễ tân đổi phòng giữa chừng, hay chặn?

## 4. Hộp tin nhắn gộp

HANZ gom tin nhắn khách từ Booking.com, Expedia và Airbnb về một màn hình.
- [ ] Chưa cần chat. Ghi lại để làm sau phần nhận đơn qua email (mục 9 bước 5): màn "Cần xem tay" có thể mở rộng thành hộp thư chung.

## 5. Đóng gói và bán phần mềm cho khách sạn khác

Cách HANZ bán:
- Tính tiền theo số phòng mỗi tháng: 25.000đ/phòng/tháng, tối thiểu 250.000đ/tháng.
- Gói miễn phí có giới hạn (2 người dùng, 3 kênh).
- Dùng thử 15 ngày, cam kết hoàn tiền.
- Bảng so sánh "nhập tay và dùng phần mềm" bằng con số.

Việc nên làm:
- [ ] Chủ dự án chốt cách tính giá: theo phòng, theo khách sạn hay theo đơn.
- [ ] Làm bảng so sánh bằng **số liệu thật** của khách sạn Richard (thời gian nhập đơn, số đơn sai và sót mỗi tháng), không dùng số ước tính.

## 6. Google Hotels và đặt phòng trực tiếp

HANZ đưa khách sạn lên Google Maps kèm link đặt phòng miễn phí và quảng cáo Hotel Ads.
- [ ] Để tới lúc làm app Khách (mục 9 bước 6). Google Hotels thiên về phòng đêm, nên trước mắt chỉ cần hồ sơ Google Business có link về app.

## 7. Số liệu tóm tắt trên màn báo cáo

- [ ] Một dòng đầu màn báo cáo (mục 9 bước 4): công suất phòng, doanh thu trung bình mỗi phòng, so với tuần trước.

## Không nên học từ HANZ

- Gắn mác "AI" cho một bảng quy tắc.
- Hứa "kết nối 200+ kênh". Mình chỉ cần G2J và ezCloud chạy tốt.
- Bán gói tự cài máy chủ song song với bản cloud.
- Để nội dung mẫu và link chết trên trang bán hàng.
