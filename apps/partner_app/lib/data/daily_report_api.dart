import 'api_client.dart';

int _int(Object? v) => (v as num).toInt();

/// Tiền ghi trong ngày bằng một hình thức; hai số tách riêng, không trừ sẵn.
class DailyMoney {
  const DailyMoney({
    required this.receivedVnd,
    required this.reducedVnd,
    this.unconfirmedVnd = 0,
  });

  factory DailyMoney.fromJson(Map<String, Object?> json) => DailyMoney(
    receivedVnd: _int(json['receivedVnd']),
    reducedVnd: _int(json['reducedVnd']),
    unconfirmedVnd: _int(json['unconfirmedVnd'] ?? 0),
  );

  final int receivedVnd;

  /// Hoàn hoặc sửa bớt, số dương.
  final int reducedVnd;

  /// Phần của [receivedVnd] chưa xác nhận; tiền mặt luôn bằng 0.
  final int unconfirmedVnd;
}

/// Báo cáo một ngày lịch theo giờ khách sạn. Không có mã đơn, thông tin khách.
class DailyReport {
  const DailyReport({
    required this.date,
    required this.today,
    required this.checkedIn,
    required this.checkedOut,
    required this.cash,
    required this.banking,
    required this.cancelled,
    required this.noShow,
    required this.pendingReviews,
  });

  factory DailyReport.fromJson(Map<String, Object?> json) {
    final stays = json['stays'] as Map<String, Object?>;
    final money = json['money'] as Map<String, Object?>;
    final bookings = json['bookings'] as Map<String, Object?>;
    final now = json['now'] as Map<String, Object?>;
    final banking = money['banking'] as Map<String, Object?>;
    return DailyReport(
      date: json['date'] as String,
      today: json['today'] as String,
      checkedIn: _int(stays['checkedIn']),
      checkedOut: _int(stays['checkedOut']),
      cash: DailyMoney.fromJson(money['cash'] as Map<String, Object?>),
      // Thiếu phần chưa xác nhận thì báo dữ liệu sai, không coi là 0.
      banking: DailyMoney.fromJson({
        ...banking,
        'unconfirmedVnd': banking['unconfirmedVnd'] as num,
      }),
      cancelled: _int(bookings['cancelled']),
      noShow: _int(bookings['noShow']),
      pendingReviews: _int(now['pendingReviews']),
    );
  }

  /// `YYYY-MM-DD`.
  final String date;

  /// Hôm nay theo máy chủ; bằng [date] thì ngày chưa hết.
  final String today;

  /// Đơn vị là phòng; chuyển phòng không thêm lượt.
  final int checkedIn;
  final int checkedOut;
  final DailyMoney cash;
  final DailyMoney banking;

  /// Đơn vị là đơn.
  final int cancelled;
  final int noShow;

  /// Khoản chuyển khoản chờ duyệt lúc tải, không theo [date].
  final int pendingReviews;

  bool get unfinished => date == today;
}

/// Backend `GET /reports/daily`: Chủ, Quản lý, Kế toán
/// (`StaffPolicy.viewSettlements`). Lỗi ném [ApiException].
abstract interface class DailyReportApi {
  /// [date] dạng `YYYY-MM-DD`, không nhận ngày tương lai.
  Future<DailyReport> daily(String date);
}

class HttpDailyReportApi implements DailyReportApi {
  HttpDailyReportApi(this.client);

  final ApiClient client;

  @override
  Future<DailyReport> daily(String date) async {
    final Object? body;
    try {
      body = await client.get('reports/daily', {'date': date});
    } on ApiException catch (e) {
      if (e.statusCode != 404) rethrow;
      // App lên trước máy chủ: chưa có đường dẫn này.
      throw const ApiException(
        'Máy chủ chưa có Báo cáo ngày. Cần cập nhật máy chủ rồi thử lại.',
        statusCode: 404,
      );
    }
    try {
      return DailyReport.fromJson(body as Map<String, Object?>);
    } on TypeError {
      throw const ApiException(
        'Dữ liệu từ máy chủ không đúng. Thử lại sau.',
        statusCode: 200,
        errorCode: ApiException.invalidResponseCode,
      );
    }
  }
}
