import 'api_client.dart';
import 'hotel_time.dart';

/// Trạng thái đối soát của một đơn, khớp view `booking_settlement`.
const settlementStates = ['open', 'counted', 'not_counted', 'needs_review'];

int _int(Object? v) => (v as num).toInt();
int? _intOrNull(Object? v) => (v as num?)?.toInt();

class G2jPeriod {
  const G2jPeriod({
    required this.month,
    required this.half,
    required this.from,
    required this.to,
  });

  factory G2jPeriod.fromJson(Map<String, Object?> json) => G2jPeriod(
    month: json['month'] as String,
    half: _int(json['half']),
    from: json['from'] as String,
    to: json['to'] as String,
  );

  /// `YYYY-MM`.
  final String month;

  /// 1 = ngày 01–15, 2 = 16–cuối tháng.
  final int half;

  /// `YYYY-MM-DD`, tính cả hai đầu.
  final String from;
  final String to;
}

/// Tổng các đơn đã vào tổng. Máy chủ cộng sẵn; app chỉ hiện, không tính lại.
class G2jTotals {
  const G2jTotals({
    required this.bookings,
    required this.commissionBaseVnd,
    required this.debtVnd,
    required this.commissionVnd,
    required this.serviceFeeVnd,
    required this.channelNetVnd,
  });

  factory G2jTotals.fromJson(Map<String, Object?> json) => G2jTotals(
    bookings: _int(json['bookings']),
    commissionBaseVnd: _int(json['commissionBaseVnd']),
    debtVnd: _int(json['debtVnd']),
    commissionVnd: _int(json['commissionVnd']),
    serviceFeeVnd: _int(json['serviceFeeVnd']),
    channelNetVnd: _int(json['channelNetVnd']),
  );

  final int bookings;
  final int commissionBaseVnd;

  /// Phần kênh thu hộ = gốc hoa hồng − khách sạn thu.
  final int debtVnd;
  final int commissionVnd;
  final int serviceFeeVnd;

  /// Kênh còn phải trả khách sạn. Âm = khách sạn nợ kênh.
  final int channelNetVnd;
}

/// Phần để riêng, không cộng vào tổng.
class G2jPending {
  const G2jPending({
    required this.needsReview,
    required this.open,
    required this.notCounted,
    required this.extraNotCommissionedVnd,
    required this.bookingsWithUnconfirmedBanking,
  });

  factory G2jPending.fromJson(Map<String, Object?> json) => G2jPending(
    needsReview: _int(json['needsReview']),
    open: _int(json['open']),
    notCounted: _int(json['notCounted']),
    extraNotCommissionedVnd: _int(json['extraNotCommissionedVnd']),
    bookingsWithUnconfirmedBanking: _int(
      json['bookingsWithUnconfirmedBanking'],
    ),
  );

  final int needsReview;
  final int open;
  final int notCounted;
  final int extraNotCommissionedVnd;
  final int bookingsWithUnconfirmedBanking;
}

/// Một đơn trong kỳ. Không có tên, số điện thoại khách.
class G2jLine {
  const G2jLine({
    required this.bookingId,
    required this.bookingCode,
    required this.externalCode,
    required this.bookingStatus,
    required this.nonRefundable,
    required this.state,
    required this.settleOn,
    required this.commissionBaseVnd,
    required this.hotelCollectedVnd,
    required this.extraCollectedVnd,
    required this.commissionVnd,
    required this.serviceFeeVnd,
    required this.channelNetVnd,
    required this.debtVnd,
    required this.bankingUnconfirmed,
    required this.inTotals,
  });

  factory G2jLine.fromJson(Map<String, Object?> json) {
    final state = json['state'] as String;
    if (!settlementStates.contains(state)) {
      throw const FormatException('unknown state');
    }
    return G2jLine(
      bookingId: json['bookingId'] as String,
      bookingCode: json['bookingCode'] as String,
      externalCode: json['externalCode'] as String?,
      bookingStatus: json['bookingStatus'] as String,
      nonRefundable: json['nonRefundable'] as bool,
      state: state,
      settleOn: json['settleOn'] as String,
      commissionBaseVnd: _intOrNull(json['commissionBaseVnd']),
      hotelCollectedVnd: _int(json['hotelCollectedVnd']),
      extraCollectedVnd: _int(json['extraCollectedVnd']),
      commissionVnd: _intOrNull(json['commissionVnd']),
      serviceFeeVnd: _intOrNull(json['serviceFeeVnd']),
      channelNetVnd: _intOrNull(json['channelNetVnd']),
      debtVnd: _intOrNull(json['debtVnd']),
      bankingUnconfirmed: _int(json['bankingUnconfirmed']),
      inTotals: json['inTotals'] as bool,
    );
  }

  final String bookingId;
  final String bookingCode;
  final String? externalCode;

  /// `held`, `confirmed`, `cancelled`, `expired`.
  final String bookingStatus;
  final bool nonRefundable;
  final String state;

  /// Ngày check-out `YYYY-MM-DD` theo múi giờ khách sạn.
  final String settleOn;
  final int? commissionBaseVnd;
  final int hotelCollectedVnd;
  final int extraCollectedVnd;
  final int? commissionVnd;
  final int? serviceFeeVnd;
  final int? channelNetVnd;
  final int? debtVnd;

  /// Số khoản chuyển khoản còn chờ duyệt hoặc duyệt lệch.
  final int bankingUnconfirmed;
  final bool inTotals;
}

class G2jReport {
  const G2jReport({
    required this.period,
    required this.termsCycle,
    required this.totals,
    required this.pending,
    required this.lines,
    required this.notes,
  });

  factory G2jReport.fromJson(Map<String, Object?> json) => G2jReport(
    period: G2jPeriod.fromJson(json['period'] as Map<String, Object?>),
    termsCycle: json['termsCycle'] as String?,
    totals: G2jTotals.fromJson(json['totals'] as Map<String, Object?>),
    pending: G2jPending.fromJson(json['pending'] as Map<String, Object?>),
    lines: [
      for (final l in json['lines'] as List<Object?>)
        G2jLine.fromJson(l as Map<String, Object?>),
    ],
    notes: [for (final n in json['notes'] as List<Object?>) n as String],
  );

  final G2jPeriod period;

  /// `null` = khách sạn chưa có điều khoản G2J.
  final String? termsCycle;
  final G2jTotals totals;
  final G2jPending pending;
  final List<G2jLine> lines;

  /// Ghi chú của máy chủ về số chưa chắc; hiện nguyên văn.
  final List<String> notes;
}

/// Đơn theo ngày ghi nhận. Tiền chỉ gồm đơn tính doanh thu.
class ChannelRecorded {
  const ChannelRecorded({
    required this.bookings,
    required this.valueVnd,
    required this.hotelCollectedVnd,
    required this.extraCollectedVnd,
    required this.bookingsWithUnconfirmedBanking,
    required this.open,
    required this.notCounted,
    required this.needsReview,
  });

  factory ChannelRecorded.fromJson(Map<String, Object?> json) =>
      ChannelRecorded(
        bookings: _int(json['bookings']),
        valueVnd: _int(json['valueVnd']),
        hotelCollectedVnd: _int(json['hotelCollectedVnd']),
        extraCollectedVnd: _int(json['extraCollectedVnd']),
        bookingsWithUnconfirmedBanking: _int(
          json['bookingsWithUnconfirmedBanking'],
        ),
        open: _int(json['open']),
        notCounted: _int(json['notCounted']),
        needsReview: _int(json['needsReview']),
      );

  final int bookings;
  final int valueVnd;
  final int hotelCollectedVnd;
  final int extraCollectedVnd;

  /// Tiền đã thu của các đơn này còn đổi được.
  final int bookingsWithUnconfirmedBanking;

  /// Ba số dưới là đơn không vào tổng.
  final int open;
  final int notCounted;
  final int needsReview;
}

/// Công nợ theo ngày trả phòng.
class ChannelSettled {
  const ChannelSettled({
    required this.bookings,
    required this.commissionVnd,
    required this.serviceFeeVnd,
    required this.channelNetVnd,
    required this.missingTerms,
    required this.open,
    required this.needsReview,
    required this.bookingsWithUnconfirmedBanking,
  });

  factory ChannelSettled.fromJson(Map<String, Object?> json) => ChannelSettled(
    bookings: _int(json['bookings']),
    commissionVnd: _int(json['commissionVnd']),
    serviceFeeVnd: _int(json['serviceFeeVnd']),
    channelNetVnd: _intOrNull(json['channelNetVnd']),
    missingTerms: _int(json['missingTerms']),
    open: _int(json['open']),
    needsReview: _int(json['needsReview']),
    bookingsWithUnconfirmedBanking: _int(
      json['bookingsWithUnconfirmedBanking'],
    ),
  );

  final int bookings;
  final int commissionVnd;
  final int serviceFeeVnd;

  /// Kênh còn phải trả khách sạn, âm = khách sạn nợ kênh. `null` = chưa biết
  /// vì kênh chưa có điều khoản.
  final int? channelNetVnd;

  /// Đơn chưa nằm trong công nợ vì kênh thiếu hoa hồng hoặc phí.
  final int missingTerms;
  final int open;
  final int needsReview;
  final int bookingsWithUnconfirmedBanking;
}

class ChannelReportRow {
  const ChannelReportRow({
    required this.channelCode,
    required this.channelName,
    required this.recorded,
    required this.settled,
  });

  factory ChannelReportRow.fromJson(Map<String, Object?> json) {
    final settled = json['settled'] as Map<String, Object?>?;
    return ChannelReportRow(
      channelCode: json['channelCode'] as String,
      channelName: json['channelName'] as String,
      recorded: ChannelRecorded.fromJson(
        json['recorded'] as Map<String, Object?>,
      ),
      settled: settled == null ? null : ChannelSettled.fromJson(settled),
    );
  }

  final String channelCode;
  final String channelName;
  final ChannelRecorded recorded;

  /// `null` = kênh khách trả thẳng, không có công nợ.
  final ChannelSettled? settled;
}

class ChannelReport {
  const ChannelReport({required this.totals, required this.channels});

  factory ChannelReport.fromJson(Map<String, Object?> json) => ChannelReport(
    totals: ChannelRecorded.fromJson(json['totals'] as Map<String, Object?>),
    channels: [
      for (final c in json['channels'] as List<Object?>)
        ChannelReportRow.fromJson(c as Map<String, Object?>),
    ],
  );

  /// Tổng mọi kênh theo ngày ghi nhận, máy chủ cộng sẵn.
  final ChannelRecorded totals;
  final List<ChannelReportRow> channels;
}

/// Một kỳ đối soát của một kênh. Kỳ dài bao nhiêu do điều khoản kênh quyết định.
class SettlementPeriod {
  const SettlementPeriod({
    required this.channelCode,
    required this.channelName,
    required this.from,
    required this.to,
    required this.ended,
    required this.counted,
    required this.open,
    required this.needsReview,
    this.missingTerms = 0,
    required this.lockedAt,
    required this.lockedBy,
  });

  factory SettlementPeriod.fromJson(Map<String, Object?> json) {
    final lockedAt = json['lockedAt'] as String?;
    return SettlementPeriod(
      channelCode: json['channelCode'] as String,
      channelName: json['channelName'] as String,
      from: json['from'] as String,
      to: json['to'] as String,
      ended: json['ended'] as bool,
      counted: _int(json['counted']),
      open: _int(json['open']),
      needsReview: _int(json['needsReview']),
      missingTerms: _int(json['missingTerms'] ?? 0),
      lockedAt: lockedAt == null ? null : parseHotelTime(lockedAt),
      lockedBy: json['lockedBy'] as String?,
    );
  }

  final String channelCode;
  final String channelName;

  /// `YYYY-MM-DD`, tính cả hai đầu.
  final String from;
  final String to;

  /// Kỳ đã hết thì mới khoá được.
  final bool ended;
  final int counted;

  /// Đơn chưa kết thúc: còn đơn này thì máy chủ không cho khoá.
  final int open;

  /// Đơn chưa có quy tắc hoặc thiếu giá: khoá được, không nằm trong tổng.
  final int needsReview;

  /// Đơn mà điều khoản kênh thiếu hoa hồng hoặc phí: khoá được, chưa có công nợ.
  final int missingTerms;

  /// `null` = chưa khoá.
  final DateTime? lockedAt;

  /// Mã nhân viên đã khoá.
  final String? lockedBy;

  bool get locked => lockedAt != null;
}

const _badData = ApiException(
  'Dữ liệu từ máy chủ không đúng. Thử lại sau.',
  statusCode: 200,
  errorCode: ApiException.invalidResponseCode,
);

/// Đối soát kênh (backend `/settlements/...`): báo cáo chỉ đọc và khoá kỳ. Xem: Chủ,
/// Quản lý, Kế toán (`StaffPolicy.viewSettlements`); lỗi ném [ApiException].
abstract interface class SettlementsApi {
  /// [month] `YYYY-MM`; [half] 1 (01–15) hoặc 2 (16–cuối tháng).
  Future<G2jReport> g2j({required String month, required int half});

  /// Tổng theo kênh; [from], [to] dạng `YYYY-MM-DD`, tính cả hai đầu.
  Future<ChannelReport> channels({required String from, required String to});

  /// Các kỳ của từng kênh trong tháng [month] `YYYY-MM`.
  Future<List<SettlementPeriod>> periods({required String month});

  /// Khoá kỳ (Chủ, Kế toán). Gửi lại kỳ đang khoá thì máy chủ không đổi gì.
  Future<void> lockPeriod(SettlementPeriod period);

  /// Mở khoá kỳ (Chủ), bắt buộc [reason]. Gửi lại cũng an toàn.
  Future<void> unlockPeriod(SettlementPeriod period, {required String reason});
}

class HttpSettlementsApi implements SettlementsApi {
  HttpSettlementsApi(this.client);

  final ApiClient client;

  @override
  Future<G2jReport> g2j({required String month, required int half}) async {
    final body = await client.get('settlements/g2j', {
      'month': month,
      'half': '$half',
    });
    try {
      return G2jReport.fromJson(body as Map<String, Object?>);
    } on TypeError {
      throw _badData;
    } on FormatException {
      throw _badData;
    }
  }

  @override
  Future<ChannelReport> channels({
    required String from,
    required String to,
  }) async {
    final body = await client.get('settlements/channels', {
      'from': from,
      'to': to,
    });
    try {
      return ChannelReport.fromJson(body as Map<String, Object?>);
    } on TypeError {
      throw _badData;
    }
  }

  @override
  Future<List<SettlementPeriod>> periods({required String month}) async {
    final body = await client.get('settlements/locks', {'month': month});
    try {
      return [
        for (final p in body as List<Object?>)
          SettlementPeriod.fromJson(p as Map<String, Object?>),
      ];
    } on TypeError {
      throw _badData;
    } on FormatException {
      throw _badData;
    }
  }

  @override
  Future<void> lockPeriod(SettlementPeriod period) => client.post(
    'settlements/locks',
    {'channelCode': period.channelCode, 'from': period.from},
  );

  @override
  Future<void> unlockPeriod(
    SettlementPeriod period, {
    required String reason,
  }) => client.post('settlements/locks/unlock', {
    'channelCode': period.channelCode,
    'from': period.from,
    'reason': reason,
  });
}
