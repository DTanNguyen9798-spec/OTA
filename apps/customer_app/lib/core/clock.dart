import 'package:flutter/foundation.dart';

import 'hotel_time.dart';

/// Đồng hồ được đưa vào từ ngoài để test điều khiển được thời gian.
/// Trả giờ treo tường của khách sạn (xem hotel_time.dart).
typedef Clock = DateTime Function();

/// Đồng hồ thật dùng khi chạy app: bây giờ theo giờ khách sạn.
DateTime systemClock() => toHotelTime(DateTime.now());

/// Độ lệch đồng hồ nhỏ hơn mức này thì không bù.
const Duration clockSkewTolerance = Duration(minutes: 1);

/// Đồng hồ bù theo giờ máy chủ, cho máy đặt sai giờ. Báo người nghe khi độ lệch đổi.
///
/// Truyền [call] làm [Clock]. Mọi "bây giờ" và hạn giữ chỗ cùng tính trên đồng hồ này
/// nên không nơi nào được bù thêm lần nữa.
class ServerClock extends ChangeNotifier {
  ServerClock([this._device = systemClock]);

  final Clock _device;
  Duration _offset = Duration.zero;

  DateTime call() => _device().add(_offset);

  /// [instant]: giờ máy chủ vừa nhận được.
  ///
  /// Chỉ đổi độ lệch khi khác mức đang bù từ [clockSkewTolerance] trở lên: lệch nhỏ
  /// không bù, và độ trễ mạng không làm đồng hồ nhảy qua lại.
  void observe(DateTime instant) {
    final measured = toHotelTime(instant).difference(_device());
    if ((measured - _offset).abs() < clockSkewTolerance) return;
    _offset = measured;
    notifyListeners();
  }
}
