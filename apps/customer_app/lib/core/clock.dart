/// Đồng hồ được đưa vào từ ngoài để test điều khiển được thời gian.
typedef Clock = DateTime Function();

/// Đồng hồ thật dùng khi chạy app.
DateTime systemClock() => DateTime.now();
