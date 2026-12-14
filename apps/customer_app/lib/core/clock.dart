import 'hotel_time.dart';

/// Đồng hồ được đưa vào từ ngoài để test điều khiển được thời gian.
/// Trả giờ treo tường của khách sạn (xem hotel_time.dart).
typedef Clock = DateTime Function();

/// Đồng hồ thật dùng khi chạy app: bây giờ theo giờ khách sạn.
DateTime systemClock() => toHotelTime(DateTime.now());
