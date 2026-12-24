import 'api_client.dart';
import 'hotel_time.dart';

/// Ngưỡng nhắc đóng một kênh. [threshold] `null` là không nhắc.
class ChannelThreshold {
  const ChannelThreshold({
    required this.channelCode,
    required this.channelName,
    required this.threshold,
  });

  factory ChannelThreshold.fromJson(Map<String, Object?> json) =>
      ChannelThreshold(
        channelCode: json['channelCode'] as String,
        channelName: json['channelName'] as String,
        threshold: json['threshold'] as int?,
      );

  final String channelCode;
  final String channelName;

  /// "Còn từ chừng này phòng trở xuống thì nhắc đóng".
  final int? threshold;
}

/// Khoảng ngưỡng hợp lệ, giống backend.
const channelThresholdBounds = (min: 0, max: 1000);

/// Một hạng phòng sắp hết và các kênh nên đóng. App không tự đóng kênh.
class ChannelCloseAlert {
  const ChannelCloseAlert({
    required this.roomTypeId,
    required this.roomTypeName,
    required this.roomsLeft,
    required this.firstAt,
    required this.channelNames,
  });

  factory ChannelCloseAlert.fromJson(Map<String, Object?> json) =>
      ChannelCloseAlert(
        roomTypeId: json['roomTypeId'] as String,
        roomTypeName: json['roomTypeName'] as String,
        roomsLeft: json['roomsLeft'] as int,
        firstAt: parseHotelTime(json['firstAt'] as String),
        channelNames: [
          for (final c in json['channels'] as List<Object?>)
            (c as Map<String, Object?>)['channelName'] as String,
        ],
      );

  final String roomTypeId;
  final String roomTypeName;
  final int roomsLeft;

  /// Giờ khách sạn.
  final DateTime firstAt;
  final List<String> channelNames;
}

/// Backend `hotel/channel-thresholds`, `hotel/channel-close-alerts`. Lỗi ném
/// [ApiException]. Sửa ngưỡng chỉ Chủ, Quản lý; cảnh báo thì kế toán bị 403.
abstract interface class ChannelClosingApi {
  Future<List<ChannelThreshold>> thresholds();

  /// [threshold] `null`: không nhắc kênh này.
  Future<ChannelThreshold> updateThreshold(String channelCode, int? threshold);

  Future<List<ChannelCloseAlert>> closeAlerts();
}

class HttpChannelClosingApi implements ChannelClosingApi {
  HttpChannelClosingApi(this.client);

  final ApiClient client;

  @override
  Future<List<ChannelThreshold>> thresholds() async =>
      (await client.get('hotel/channel-thresholds') as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(ChannelThreshold.fromJson)
          .toList();

  @override
  Future<ChannelThreshold> updateThreshold(
    String channelCode,
    int? threshold,
  ) async => ChannelThreshold.fromJson(
    await client.put('hotel/channel-thresholds/$channelCode', {
      'threshold': threshold,
    }) as Map<String, Object?>,
  );

  @override
  Future<List<ChannelCloseAlert>> closeAlerts() async =>
      (await client.get('hotel/channel-close-alerts') as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(ChannelCloseAlert.fromJson)
          .toList();
}
