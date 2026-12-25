import 'api_client.dart';
import 'hotel_time.dart';

int _int(Object? v) => (v as num).toInt();
DateTime? _time(Object? v) => v == null ? null : parseHotelTime(v as String);

/// Máy chủ trả 409 với mã này khi tiền trong két đã đổi từ lúc tải (có khoản
/// mới, người khác vừa kết ca): tải lại rồi mới kết.
const cashShiftChanged = 'cash_shift_changed';

/// Khoản chi của ca đã kết: không huỷ được nữa.
const cashShiftClosed = 'cash_shift_closed';

class StaffRef {
  const StaffRef({required this.code, required this.displayName});

  factory StaffRef.fromJson(Map<String, Object?> json) => StaffRef(
    code: json['code'] as String,
    displayName: json['displayName'] as String,
  );

  static StaffRef? maybe(Object? json) =>
      json == null ? null : StaffRef.fromJson(json as Map<String, Object?>);

  final String code;
  final String displayName;
}

/// Khoản chi lặt vặt lấy từ két. Ghi nhầm thì huỷ (dòng vẫn giữ, có người huỷ).
class CashExpense {
  const CashExpense({
    required this.id,
    required this.amountVnd,
    required this.reason,
    required this.createdAt,
    required this.createdBy,
    this.voidedAt,
    this.voidedBy,
  });

  factory CashExpense.fromJson(Map<String, Object?> json) => CashExpense(
    id: json['id'] as String,
    amountVnd: _int(json['amountVnd']),
    reason: json['reason'] as String,
    createdAt: _time(json['createdAt'])!,
    createdBy: StaffRef.fromJson(json['createdBy'] as Map<String, Object?>),
    voidedAt: _time(json['voidedAt']),
    voidedBy: StaffRef.maybe(json['voidedBy']),
  );

  final String id;
  final int amountVnd;
  final String reason;

  /// Giờ khách sạn.
  final DateTime createdAt;
  final StaffRef createdBy;
  final DateTime? voidedAt;
  final StaffRef? voidedBy;

  bool get voided => voidedAt != null;
}

/// Két đang mở: số lúc tải, chưa chốt.
class CurrentCashShift {
  const CurrentCashShift({
    required this.shiftId,
    required this.openedAt,
    required this.previousClosedAt,
    required this.cashInVnd,
    required this.cashOutVnd,
    required this.expensesVnd,
    required this.expenses,
  });

  factory CurrentCashShift.fromJson(Map<String, Object?> json) {
    final shift = json['shift'] as Map<String, Object?>?;
    return CurrentCashShift(
      shiftId: shift?['id'] as String?,
      openedAt: _time(shift?['openedAt']),
      previousClosedAt: _time(json['previousClosedAt']),
      cashInVnd: _int(json['cashInVnd']),
      cashOutVnd: _int(json['cashOutVnd']),
      expensesVnd: _int(json['expensesVnd']),
      expenses: [
        for (final e in json['expenses'] as List<Object?>)
          CashExpense.fromJson(e as Map<String, Object?>),
      ],
    );
  }

  /// `null` = chưa ghi tiền mặt hay khoản chi nào từ lần kết trước.
  final String? shiftId;
  final DateTime? openedAt;
  final DateTime? previousClosedAt;

  /// Tiền mặt thu vào.
  final int cashInVnd;

  /// Hoàn, sửa bớt bằng tiền mặt (số dương).
  final int cashOutVnd;

  /// Tổng khoản chi chưa huỷ.
  final int expensesVnd;
  final List<CashExpense> expenses;

  /// Tiền phải có trong két khi đầu ca có [openingVnd].
  int expectedWith(int openingVnd) =>
      openingVnd + cashInVnd - cashOutVnd - expensesVnd;
}

/// Phiếu kết ca đã chốt. Số do máy chủ cộng; không sửa, không xoá.
class ClosedCashShift {
  const ClosedCashShift({
    required this.id,
    required this.seq,
    required this.openedAt,
    required this.closedAt,
    required this.closedBy,
    required this.openingCashVnd,
    required this.cashInVnd,
    required this.cashOutVnd,
    required this.expensesVnd,
    required this.expectedCashVnd,
    required this.countedCashVnd,
    required this.differenceVnd,
    required this.expenseCount,
    this.note,
    this.expenses,
  });

  factory ClosedCashShift.fromJson(Map<String, Object?> json) =>
      ClosedCashShift(
        id: json['id'] as String,
        seq: _int(json['seq']),
        openedAt: _time(json['openedAt'])!,
        closedAt: _time(json['closedAt'])!,
        closedBy: StaffRef.fromJson(json['closedBy'] as Map<String, Object?>),
        openingCashVnd: _int(json['openingCashVnd']),
        cashInVnd: _int(json['cashInVnd']),
        cashOutVnd: _int(json['cashOutVnd']),
        expensesVnd: _int(json['expensesVnd']),
        expectedCashVnd: _int(json['expectedCashVnd']),
        countedCashVnd: _int(json['countedCashVnd']),
        differenceVnd: _int(json['differenceVnd']),
        expenseCount: _int(json['expenseCount']),
        note: json['note'] as String?,
        expenses: switch (json['expenses']) {
          final List<Object?> list => [
            for (final e in list)
              CashExpense.fromJson(e as Map<String, Object?>),
          ],
          _ => null,
        },
      );

  final String id;

  /// Thứ tự phiếu, để tải trang sau.
  final int seq;
  final DateTime openedAt;
  final DateTime closedAt;
  final StaffRef closedBy;
  final int openingCashVnd;
  final int cashInVnd;
  final int cashOutVnd;
  final int expensesVnd;
  final int expectedCashVnd;
  final int countedCashVnd;

  /// Dương là thừa, âm là thiếu.
  final int differenceVnd;
  final int expenseCount;

  /// Ghi chú thừa/thiếu nhập lúc kết; `null` khi không ghi (hoặc máy chủ cũ).
  final String? note;

  /// Chỉ có ở [CashShiftApi.detail].
  final List<CashExpense>? expenses;
}

/// Một khoản tiền mặt của ca đã kết. Chỉ có mã đơn, không thông tin khách.
class CashShiftPayment {
  const CashShiftPayment({
    required this.id,
    required this.bookingCode,
    required this.kind,
    required this.amountVnd,
    required this.createdAt,
  });

  factory CashShiftPayment.fromJson(Map<String, Object?> json) =>
      CashShiftPayment(
        id: json['id'] as String,
        bookingCode: json['bookingCode'] as String,
        kind: json['kind'] as String,
        amountVnd: _int(json['amountVnd']),
        createdAt: _time(json['createdAt'])!,
      );

  final String id;
  final String bookingCode;

  /// `booking` hoặc `extra`.
  final String kind;

  /// Âm là hoàn hoặc sửa bớt.
  final int amountVnd;

  /// Giờ khách sạn.
  final DateTime createdAt;
}

/// "Thừa 5.000 đ", "Thiếu 5.000 đ", "Khớp".
String cashDifferenceLabel(int differenceVnd, String Function(int) vnd) =>
    differenceVnd == 0
    ? 'Khớp'
    : differenceVnd > 0
    ? 'Thừa ${vnd(differenceVnd)}'
    : 'Thiếu ${vnd(-differenceVnd)}';

/// Backend `cash-shifts` (câu 102). Kết ca, khoản chi: Chủ, Quản lý, Lễ tân
/// (`StaffPolicy.closeCashShifts`); xem lại phiếu: Chủ, Quản lý
/// (`viewCashShifts`). Lỗi ném [ApiException], kể cả khi phản hồi sai dạng.
abstract interface class CashShiftApi {
  Future<CurrentCashShift> current();

  /// [requestId] giữ nguyên khi gửi lại: máy chủ không ghi trùng.
  Future<CashExpense> addExpense({
    required String requestId,
    required int amountVnd,
    required String reason,
  });

  /// Gọi lại khoản đã huỷ thì không đổi gì.
  Future<CashExpense> voidExpense(String expenseId);

  /// [seen] là két người kết ca đang thấy: đã đổi thì 409 [cashShiftChanged].
  /// [note] giải thích thừa/thiếu, không bắt buộc; gửi lại phải giữ nguyên.
  Future<ClosedCashShift> close({
    required String requestId,
    required int openingCashVnd,
    required int countedCashVnd,
    required CurrentCashShift seen,
    String? note,
  });

  /// Mới nhất trước; [before] là [ClosedCashShift.seq] của dòng cuối trang trước.
  Future<List<ClosedCashShift>> list({int? before, int limit});

  Future<ClosedCashShift> detail(String shiftId);

  /// Từng khoản tiền mặt của phiếu, cũ nhất trước; [after] là
  /// [CashShiftPayment.id] của dòng cuối trang trước.
  Future<List<CashShiftPayment>> payments(
    String shiftId, {
    String? after,
    int limit,
  });
}

const cashShiftPageSize = 30;
const cashShiftPaymentsPageSize = 50;

/// Trần của máy chủ.
const cashShiftNoteMax = 200;

class HttpCashShiftApi implements CashShiftApi {
  HttpCashShiftApi(this.client);

  final ApiClient client;

  static const _badData = ApiException(
    'Dữ liệu từ máy chủ không đúng. Thử lại sau.',
    statusCode: 200,
    errorCode: ApiException.invalidResponseCode,
  );

  static T _parse<T>(Object? json, T Function(Object? json) read) {
    try {
      return read(json);
    } on TypeError {
      throw _badData;
    } on FormatException {
      throw _badData;
    }
  }

  static Map<String, Object?> _map(Object? json) =>
      json as Map<String, Object?>;

  @override
  Future<CurrentCashShift> current() async {
    final Object? body;
    try {
      body = await client.get('cash-shifts/current');
    } on ApiException catch (e) {
      if (e.statusCode != 404) rethrow;
      // App lên trước máy chủ: chưa có đường dẫn này.
      throw const ApiException(
        'Máy chủ chưa có Kết ca. Cần cập nhật máy chủ rồi thử lại.',
        statusCode: 404,
      );
    }
    return _parse(body, (j) => CurrentCashShift.fromJson(_map(j)));
  }

  @override
  Future<CashExpense> addExpense({
    required String requestId,
    required int amountVnd,
    required String reason,
  }) async => _parse(
    await client.post('cash-shifts/current/expenses', {
      'requestId': requestId,
      'amountVnd': amountVnd,
      'reason': reason,
    }),
    (j) => CashExpense.fromJson(_map(j)),
  );

  @override
  Future<CashExpense> voidExpense(String expenseId) async => _parse(
    await client.post(
      'cash-shifts/expenses/${Uri.encodeComponent(expenseId)}/void',
      const {},
    ),
    (j) => CashExpense.fromJson(_map(j)),
  );

  @override
  Future<ClosedCashShift> close({
    required String requestId,
    required int openingCashVnd,
    required int countedCashVnd,
    required CurrentCashShift seen,
    String? note,
  }) async => _parse(
    await client.post('cash-shifts/current/close', {
      'requestId': requestId,
      'openingCashVnd': openingCashVnd,
      'countedCashVnd': countedCashVnd,
      // Không ghi thì không gửi: máy chủ cũ không nhận trường lạ.
      'note': ?note,
      'expected': {
        'shiftId': seen.shiftId,
        'cashInVnd': seen.cashInVnd,
        'cashOutVnd': seen.cashOutVnd,
        'expensesVnd': seen.expensesVnd,
      },
    }),
    (j) => ClosedCashShift.fromJson(_map(j)),
  );

  @override
  Future<List<ClosedCashShift>> list({
    int? before,
    int limit = cashShiftPageSize,
  }) async => _parse(
    await client.get('cash-shifts', {
      'limit': '$limit',
      if (before != null) 'before': '$before',
    }),
    (j) => [
      for (final s in j as List<Object?>) ClosedCashShift.fromJson(_map(s)),
    ],
  );

  @override
  Future<ClosedCashShift> detail(String shiftId) async => _parse(
    await client.get('cash-shifts/${Uri.encodeComponent(shiftId)}'),
    (j) => ClosedCashShift.fromJson(_map(j)),
  );

  @override
  Future<List<CashShiftPayment>> payments(
    String shiftId, {
    String? after,
    int limit = cashShiftPaymentsPageSize,
  }) async {
    final Object? body;
    try {
      body = await client.get(
        'cash-shifts/${Uri.encodeComponent(shiftId)}/payments',
        {'limit': '$limit', 'after': ?after},
      );
    } on ApiException catch (e) {
      if (e.statusCode != 404) rethrow;
      // Phiếu vừa mở được mà 404: máy chủ chưa có đường dẫn này.
      throw const ApiException(
        'Máy chủ chưa có danh sách khoản tiền mặt. Cần cập nhật máy chủ.',
        statusCode: 404,
      );
    }
    return _parse(
      body,
      (j) => [
        for (final p in j as List<Object?>) CashShiftPayment.fromJson(_map(p)),
      ],
    );
  }
}
