import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'front_desk_api.dart';
import 'models.dart';
import 'payments_api.dart';
import 'stay_guest_api.dart';
import 'hotel_time.dart';

/// `uncleaned`: khách đã trả mà chưa ai bấm "Đã dọn xong" (câu 101: A), chỉ để nhắc, vẫn bán
/// và nhận khách được. `cleaning`: còn trong phút dọn máy chủ giữ (`occupiedUntil`), không bán.
enum RoomState {
  free,
  awaiting,
  occupied,
  overdue,
  uncleaned,
  cleaning,
  inactive,
}

/// Khách đang ở còn từng này giờ trở xuống thì quầy được nhắc. Tài liệu nghiệp vụ
/// chưa nêu ngưỡng, 15 phút là số tạm chọn.
const endingSoonWithin = Duration(minutes: 15);

/// Cảnh báo "Full Day" của một ngày lịch, một hạng. Chỉ có số đếm, không có gì về
/// khách.
class FullDayAlert {
  const FullDayAlert({
    required this.date,
    required this.type,
    required this.dayStays,
    required this.totalRooms,
    required this.otherStays,
  });

  /// Ngày lịch, 00:00 giờ khách sạn.
  final DateTime date;
  final RoomType type;

  /// Số lượt theo ngày chiếm ngày đó.
  final int dayStays;

  /// Số phòng của hạng (không tính phòng ngừng dùng).
  final int totalRooms;

  /// Số lượt theo giờ và qua đêm cùng hạng vào ngày đó.
  final int otherStays;
}

/// Thao tác không làm được. [message] hiển thị thẳng cho lễ tân.
class FrontDeskException implements Exception {
  const FrontDeskException(
    this.message, {
    this.outcomeUnknown = false,
    this.errorCode,
  });
  final String message;

  /// Mã lỗi của máy chủ, nếu có.
  final String? errorCode;

  /// Mất mạng hoặc máy chủ trả lời lạ: thao tác có thể đã được ghi.
  final bool outcomeUnknown;
}

/// Một đơn nạp riêng để xem chi tiết (`GET /bookings/:id`), thường là đơn cũ mở từ
/// màn đối soát. Không nằm trong [FrontDeskStore.bookings] nên không vào danh sách,
/// số đếm, chuông hay sơ đồ phòng.
class OpenedBooking {
  OpenedBooking._(this.id);

  final String id;
  Booking? _booking;
  String? _error;
  bool _notFound = false;
  int _sequence = 0;
  int _applied = 0;

  /// `null` khi chưa tải được, hoặc không còn xem được.
  Booking? get booking => _booking;

  /// Lỗi của lần tải gần nhất; lỗi mạng thì [booking] cũ vẫn giữ.
  String? get error => _error;

  /// Máy chủ báo không có đơn này: tải lại cũng vô ích.
  bool get notFound => _notFound;

  bool get loading => _sequence > _applied;
}

/// Trạng thái quầy lễ tân, đọc từ máy chủ.
///
/// Mọi thao tác gửi lên máy chủ rồi tải lại; PostgreSQL là nơi chặn trùng. Các
/// kiểm tra ở đây chỉ để ẩn nút và lọc phòng cho đúng.
class FrontDeskStore extends ChangeNotifier {
  FrontDeskStore(
    this.api, {
    this.clock = hotelNow,
    this.stayGuests,
    this.payments,
    this.role,
  });

  final FrontDeskApi api;

  /// Hồ sơ khai lưu trú. `null` thì chi tiết đơn không hiện nút hồ sơ.
  final StayGuestApi? stayGuests;

  /// Giá thật và khoản thu. `null` thì chi tiết đơn không hiện nút.
  final PaymentsApi? payments;

  /// Vai trò người đăng nhập, chỉ để ẩn hiện nút.
  final String? Function()? role;

  /// Xoá hồ sơ lưu trú nhập nhầm: chỉ chủ, như `Staff.canDeleteStayGuests`.
  bool get canDeleteStayGuests => role?.call() == 'owner';
  final DateTime Function() clock;

  /// Danh sách đơn tải tới bây giờ cộng khoảng này (máy chủ cho tối đa 366 ngày).
  static const listAhead = Duration(days: 360);

  List<Room> _rooms = const [];
  List<Booking> _bookings = const [];

  /// Chỉ mục tính từ [_bookings], bỏ khi tải dữ liệu mới. Sơ đồ phòng hỏi từng
  /// phòng mỗi giây, quét lại cả danh sách (tới một năm đơn) thì giật máy.
  Map<String, List<Stay>>? _roomStays;
  Map<String, Booking>? _stayBookings;

  /// Máy chủ đã trả 200 cho "Nhận đơn". Tải lại có hỏng cũng không reo tiếp.
  final Set<String> _acknowledged = {};

  /// Đơn đang mở nạp riêng, theo id. Xem [openBooking].
  final Map<String, OpenedBooking> _opened = {};

  /// Số thao tác chưa xong hẳn; [_idle] khác `null` khi còn. Xem [untilDone].
  int _unfinished = 0;
  Completer<void>? _idle;
  int _refreshSequence = 0;
  int _appliedSequence = 0;
  bool _disposed = false;
  bool _busy = false;
  DateTime? _loadedAt;
  String? _loadError;
  List<SaleChannel>? _channels;
  int _channelSequence = 0;
  int _appliedChannelSequence = 0;
  bool _backupAlertsPaused = false;
  int _alertSequence = 0;
  int _appliedAlertSequence = 0;

  DateTime get now => clock();
  List<Room> get rooms => _rooms;
  List<Booking> get bookings => _bookings;

  /// `null` là chưa tải được lần nào.
  DateTime? get loadedAt => _loadedAt;

  /// Lỗi của lần tải gần nhất; dữ liệu cũ vẫn giữ.
  String? get loadError => _loadError;

  /// Kênh bán đang bật, theo lần tải được gần nhất. `null` là chưa tải được lần nào.
  /// Tải hỏng thì giữ danh sách cũ và không báo lỗi: quầy không cần danh sách này để
  /// nhận khách hay xác nhận đơn (xem [channelHasExternalCode]).
  List<SaleChannel>? get channels => _channels;

  /// Kênh của đơn có cấp mã đơn không. `null` là chưa biết: chưa tải được danh sách
  /// kênh, hoặc kênh đã tắt (đơn cũ vẫn xác nhận được). Chưa biết thì vẫn cho nhập mã,
  /// máy chủ là nơi kiểm.
  bool? channelHasExternalCode(Booking booking) => _channels
      ?.where((c) => c.code == booking.channelCode)
      .firstOrNull
      ?.hasExternalCode;

  /// Kênh không nhập tay ở màn "Nhập đơn kênh": `walk_in` đã có luồng khách vãng lai
  /// (tạo đơn và nhận phòng một bước), `direct` là đơn khách tự đặt trên app Khách
  /// (mã check-in, nút ẩn danh của app Khách áp theo kênh này).
  static const handEntryExcluded = {'walk_in', 'direct'};

  /// Kênh chọn được khi nhập đơn tay. `null` là chưa tải được danh sách kênh.
  List<SaleChannel>? get entryChannels => _channels
      ?.where((c) => !handEntryExcluded.contains(c.code))
      .toList(growable: false);

  /// Tin nhắn dự phòng đang tắt vì hết hạn mức hôm nay; chuông vẫn reo. Tải hỏng thì
  /// giữ giá trị cũ (lúc đầu là false): báo nhầm "đang tắt" còn tệ hơn không báo.
  bool get backupAlertsPaused => _backupAlertsPaused;

  /// Đang gửi một thao tác, khoá nút để không gửi hai lần.
  bool get busy => _busy;

  /// Chờ thao tác đang dở (nếu có) xong, kể cả lần tải lại sau đó và mọi bước bọc
  /// trong [untilDone].
  Future<void> whenIdle() => _idle?.future ?? Future.value();

  /// Chạy [run] và tính cả chuỗi là một thao tác cho [whenIdle]: gửi, máy chủ đòi xác
  /// nhận, hỏi người dùng, gửi lại.
  Future<void> untilDone(Future<void> Function() run) async {
    _unfinished++;
    final idle = _idle ??= Completer<void>();
    try {
      await run();
    } finally {
      if (--_unfinished == 0) {
        _idle = null;
        idle.complete();
      }
    }
  }

  /// Đơn đang mở nạp riêng thì lấy bản đó, không thì tìm trong [bookings].
  Booking? booking(String id) =>
      _opened[id]?.booking ?? _bookings.where((b) => b.id == id).firstOrNull;

  /// Mở một đơn không cần có trong [bookings]. Đơn được tải lại cùng nhịp với danh
  /// sách và sau mỗi thao tác, tới khi [closeBooking]. Không báo [notifyListeners]
  /// ngay, chỉ báo khi tải xong, nên gọi được trong `initState`.
  OpenedBooking openBooking(String id) {
    final opened = _opened[id] = OpenedBooking._(id);
    unawaited(_loadOpened(opened));
    return opened;
  }

  /// Người khác đã mở lại cùng đơn thì giữ bản của họ.
  void closeBooking(OpenedBooking opened) {
    if (identical(_opened[opened.id], opened)) _opened.remove(opened.id);
  }

  Future<void> reloadOpened(OpenedBooking opened) {
    final done = _loadOpened(opened);
    notifyListeners();
    return done;
  }

  Future<void> _refreshOpened() =>
      Future.wait([for (final o in _opened.values) _loadOpened(o)]);

  Future<void> _loadOpened(OpenedBooking opened) async {
    if (_disposed) return;
    final sequence = ++opened._sequence;
    Booking? booking;
    String? error;
    int? status;
    try {
      booking = await api.bookingById(opened.id);
    } catch (e) {
      error = _describe(e);
      if (e is ApiException) status = e.statusCode;
    }
    // Lần tải cũ về muộn không được đè lên lần mới.
    if (_disposed || sequence < opened._applied) return;
    opened
      .._applied = sequence
      .._error = error
      .._notFound = status == 404;
    // Lỗi mạng thì giữ bản cũ. Đơn không còn hoặc vừa mất quyền xem thì bỏ.
    if (booking != null || status == 404 || status == 403) {
      opened._booking = booking;
    }
    if (identical(_opened[opened.id], opened)) notifyListeners();
  }

  /// Đơn chạm khoảng [from, to), chỉ để xem (sơ đồ ngày đã qua). Không đổi danh
  /// sách đơn của quầy, không báo [notifyListeners].
  Future<List<Booking>> bookingsBetween(DateTime from, DateTime to) async {
    try {
      final bookings = await api.bookings(from, to);
      return bookings.where((b) => b.stays.isNotEmpty).toList(growable: false);
    } catch (error) {
      throw FrontDeskException(_describe(error));
    }
  }

  Future<void> refresh() async {
    if (_disposed) return;
    // Tải riêng: danh sách kênh hỏng không được làm hỏng sơ đồ phòng và danh sách đơn.
    final side = (_refreshChannels(), _refreshAlertStatus()).wait;
    await (_refreshDesk(), _refreshOpened()).wait;
    await side;
  }

  /// Phòng và đơn.
  Future<void> _refreshDesk() async {
    if (_disposed) return;
    final sequence = ++_refreshSequence;
    try {
      final (rooms, bookings) = await (
        api.rooms(),
        api.bookings(now.subtract(const Duration(days: 1)), now.add(listAhead)),
      ).wait;
      // Lần tải cũ về muộn không được đè lên lần mới. Nhưng không bỏ lần này chỉ vì
      // đã có lần sau đang chạy: tin dồn dập trên mạng chậm thì sẽ không bao giờ hiện.
      if (_disposed || sequence < _appliedSequence) return;
      _appliedSequence = sequence;
      _rooms = rooms;
      _bookings = bookings.where((b) => b.stays.isNotEmpty).toList();
      _roomStays = null;
      _stayBookings = null;
      _loadedAt = now;
      _loadError = null;
    } catch (error) {
      if (_disposed || sequence < _appliedSequence) return;
      _appliedSequence = sequence;
      _loadError = _describe(error);
    }
    notifyListeners();
  }

  Future<void> _refreshAlertStatus() async {
    final sequence = ++_alertSequence;
    try {
      final paused = await api.backupAlertsPaused();
      if (_disposed || sequence < _appliedAlertSequence) return;
      _appliedAlertSequence = sequence;
      if (paused == _backupAlertsPaused) return;
      _backupAlertsPaused = paused;
      notifyListeners();
    } catch (_) {
      // Giữ giá trị cũ; lần tải sau thử lại.
    }
  }

  Future<void> _refreshChannels() async {
    final sequence = ++_channelSequence;
    try {
      final channels = await api.channels();
      if (_disposed || sequence < _appliedChannelSequence) return;
      _appliedChannelSequence = sequence;
      _channels = List.unmodifiable(channels);
      notifyListeners();
    } catch (_) {
      // Giữ danh sách cũ; lần tải sau thử lại.
    }
  }

  static String _describe(Object? error) => switch (error) {
    ParallelWaitError(errors: (final first, final second)) => _describe(
      first ?? second,
    ),
    AsyncError(:final error) => _describe(error),
    ApiException(:final message) => message,
    _ => 'Dữ liệu máy chủ gửi về không đọc được. Hãy cập nhật app.',
  };

  /// Đơn chờ nhận: đơn còn hạn đứng trước, trong mỗi nhóm chờ lâu nhất đứng
  /// đầu. Đơn đã quá giờ trả vẫn phải nhận nhưng không được che đơn còn hạn.
  List<Booking> get newBookings {
    final at = now;
    // Khách đang trong phòng thì chưa coi là quá giờ; lượt đã huỷ không tính.
    int past(Booking b) =>
        b.stays.any(
          (s) =>
              s.status == StayStatus.checkedIn ||
              s.status == StayStatus.reserved && s.endsAt.isAfter(at),
        )
        ? 0
        : 1;
    return _bookings.where(isNew).toList()..sort((a, b) {
      final byPast = past(a).compareTo(past(b));
      return byPast != 0 ? byPast : a.waitingSince!.compareTo(b.waitingSince!);
    });
  }

  /// Máy chủ quyết định, nên đơn tới lúc mất mạng hay trước khi mở app vẫn reo.
  bool isNew(Booking booking) =>
      booking.awaitingAck && !_acknowledged.contains(booking.id);

  Future<void> acknowledge(Booking booking) => _act(() async {
    await api.acknowledge(booking.id);
    _acknowledged.add(booking.id);
  });

  Iterable<Stay> _staysIn(Room room) =>
      (_roomStays ??= _indexRooms())[room.id] ?? const <Stay>[];

  Map<String, List<Stay>> _indexRooms() {
    final index = <String, List<Stay>>{};
    for (final booking in _bookings) {
      for (final stay in [...booking.stays, ...booking.vacated]) {
        if (stay.roomId case final room?) (index[room] ??= []).add(stay);
      }
    }
    return index;
  }

  /// Lượt đã trả mà phòng còn trong giờ dọn (`occupiedUntil` database ghi).
  Stay? cleaningStay(Room room) => _staysIn(room)
      .where(
        (s) =>
            s.status == StayStatus.checkedOut &&
            (s.occupiedUntil?.isAfter(now) ?? false),
      )
      .firstOrNull;

  Stay? currentStay(Room room) =>
      _staysIn(room).where((s) => s.status == StayStatus.checkedIn).firstOrNull;

  /// Lượt đã xếp phòng này, chưa nhận và chưa hết giờ.
  Stay? nextStay(Room room) {
    final upcoming =
        _staysIn(room)
            .where(
              (s) => s.status == StayStatus.reserved && s.endsAt.isAfter(now),
            )
            .toList()
          ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    return upcoming.firstOrNull;
  }

  RoomState stateOf(Room room) {
    final current = currentStay(room);
    if (current != null) {
      return current.isOverdue(now) ? RoomState.overdue : RoomState.occupied;
    }
    if (!room.active) return RoomState.inactive;
    final next = nextStay(room);
    if (next != null && !next.startsAt.isAfter(now)) return RoomState.awaiting;
    if (uncleaned(room) != null) return RoomState.uncleaned;
    return cleaningStay(room) != null ? RoomState.cleaning : RoomState.free;
  }

  /// Nhắc "Chưa dọn" của phòng (câu 101: A). Có khách đang ở thì không nhắc: khách mới đã vào.
  RoomCleaning? uncleaned(Room room) =>
      currentStay(room) == null ? room.cleaning : null;

  /// Phải dọn gấp: chưa dọn mà khách trả muộn đã làm vướng giờ dọn (máy chủ báo), hoặc khách
  /// kế tiếp đã tới giờ vào.
  bool needsRushCleaning(Room room) {
    final cleaning = uncleaned(room);
    if (cleaning == null) return false;
    return cleaning.rush || stateOf(room) == RoomState.awaiting;
  }

  /// Nhận khách vãng lai ngay được: trống, hoặc chưa dọn mà đã hết phút dọn máy chủ giữ.
  bool canWalkIn(Room room) => switch (stateOf(room)) {
    RoomState.free => true,
    RoomState.uncleaned => cleaningStay(room) == null,
    _ => false,
  };

  /// "Đã dọn xong" cho [room]. Quầy khác bấm trước thì vẫn thành công.
  Future<void> markCleaned(Room room) async {
    final cleaning = room.cleaning;
    if (cleaning == null) return;
    await _act(() => api.markCleaned(room.id, cleaning.stayId));
  }

  /// Khách đang ở, sắp tới giờ ra. Đã quá giờ thì không tính, sơ đồ phòng báo riêng.
  bool isEndingSoon(Stay stay) =>
      stay.status == StayStatus.checkedIn &&
      !stay.isOverdue(now) &&
      stay.endsAt.difference(now) <= endingSoonWithin;

  /// Phòng có khách sắp hết giờ, sắp hết nhất đứng đầu.
  List<(Room, Stay)> get endingSoon => [
    for (final room in _rooms)
      if (currentStay(room) case final stay? when isEndingSoon(stay))
        (room, stay),
  ]..sort((a, b) => a.$2.endsAt.compareTo(b.$2.endsAt));

  /// Lượt được đếm cho "Full Day": đơn đang giữ hoặc đã xác nhận, lượt chưa nhận hoặc
  /// đang ở. Đã trả, đã huỷ, không đến, giữ chỗ hết hạn thì không đếm.
  static bool _countsForFullDay(Booking booking, Stay stay) =>
      (booking.status == BookingStatus.held ||
          booking.status == BookingStatus.confirmed) &&
      (stay.status == StayStatus.reserved ||
          stay.status == StayStatus.checkedIn);

  static DateTime _calendarDay(DateTime time) =>
      DateTime.utc(time.year, time.month, time.day);

  /// Ngày lịch lượt theo ngày chiếm: từ ngày vào tới trước ngày ra (vào 14:00 hôm
  /// nay, ra 12:00 mai là một ngày). Ra cùng ngày vào thì tính ngày vào.
  static Iterable<DateTime> _daysCovered(Stay stay) sync* {
    final last = _calendarDay(stay.endsAt);
    var day = _calendarDay(stay.startsAt);
    do {
      yield day;
      day = DateTime.utc(day.year, day.month, day.day + 1);
    } while (day.isBefore(last));
  }

  /// Cảnh báo "Full Day" (nghiệp vụ mục 1), chốt câu 61: tính theo ngày lịch, từ hôm
  /// nay. Một ngày một hạng bị cảnh báo khi số lượt theo ngày bằng (hoặc vượt) số
  /// phòng của hạng mà ngày đó vẫn còn lượt theo giờ hoặc qua đêm cùng hạng (theo ngày
  /// vào). Chỉ nhắc trên màn lễ tân, không chặn đặt phòng. Sớm nhất đứng đầu.
  List<FullDayAlert> get fullDays {
    final today = _calendarDay(now);
    final totals = <RoomType, int>{};
    for (final room in _rooms) {
      if (room.active) totals[room.type] = (totals[room.type] ?? 0) + 1;
    }
    final dayCounts = <(DateTime, RoomType), int>{};
    final otherCounts = <(DateTime, RoomType), int>{};
    for (final booking in _bookings) {
      for (final stay in booking.stays) {
        if (!_countsForFullDay(booking, stay)) continue;
        final days = stay.stayType == StayType.day
            ? _daysCovered(stay)
            : [_calendarDay(stay.startsAt)];
        final counts = stay.stayType == StayType.day ? dayCounts : otherCounts;
        for (final day in days) {
          if (day.isBefore(today)) continue;
          final key = (day, stay.type);
          counts[key] = (counts[key] ?? 0) + 1;
        }
      }
    }
    final alerts = <FullDayAlert>[];
    for (final MapEntry(key: (day, type), value: dayStays)
        in dayCounts.entries) {
      final total = totals[type] ?? 0;
      final others = otherCounts[(day, type)] ?? 0;
      if (dayStays >= total && others > 0) {
        alerts.add(
          FullDayAlert(
            date: day,
            type: type,
            dayStays: dayStays,
            totalRooms: total,
            otherStays: others,
          ),
        );
      }
    }
    return alerts..sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      return byDate != 0 ? byDate : a.type.code.compareTo(b.type.code);
    });
  }

  Booking bookingOf(Stay stay) =>
      _openedOf(stay) ??
      (_stayBookings ??= _indexStays())[stay.id] ??
      (throw StateError('Không có đơn của lượt ở'));

  Booking? _openedOf(Stay stay) => _opened.values
      .map((o) => o.booking)
      .nonNulls
      .where((b) => b.stays.any((s) => s.id == stay.id))
      .firstOrNull;

  Map<String, Booking> _indexStays() {
    final index = <String, Booking>{};
    for (final booking in _bookings) {
      for (final stay in [...booking.stays, ...booking.vacated]) {
        index.putIfAbsent(stay.id, () => booking);
      }
    }
    return index;
  }

  /// Phòng xếp được cho [stay], cùng hạng đứng trước.
  /// [forCheckIn]: khách vào ngay, nên phòng phải trống từ bây giờ.
  List<Room> roomsFor(Stay stay, {required bool forCheckIn}) {
    final free = _rooms
        .where((r) => _isAvailable(r, stay, forCheckIn: forCheckIn))
        .toList();
    return [
      ...free.where((r) => r.type == stay.type),
      ...free.where((r) => r.type != stay.type),
    ];
  }

  bool _isAvailable(Room room, Stay stay, {required bool forCheckIn}) {
    if (!room.active) return false;
    final moving = stay.status == StayStatus.checkedIn;
    final current = currentStay(room);
    if ((forCheckIn || moving) && current != null) return false;
    // Khách quá giờ chưa biết lúc nào ra, chưa xếp ai vào phòng đó.
    if (current != null && current.id != stay.id && current.isOverdue(now)) {
      return false;
    }
    // Khoảng chiếm như ràng buộc chống trùng của database: [vào, ra + phút dọn),
    // tính cả lượt đã trả. Nhận phòng thì database tính từ giờ đến thật (sớm hay
    // muộn), chuyển phòng tính từ bây giờ.
    final from = moving || forCheckIn ? now : stay.startsAt;
    // Khách đang quá giờ vẫn đang ở, nên phòng mới phải trống ngay lúc này.
    final out = moving && !stay.endsAt.isAfter(now)
        ? now.add(const Duration(minutes: 1))
        : stay.endsAt;
    // Phút dọn của chính lượt này. Chuyển phòng thì máy chủ lấy cấu hình hiện
    // tại, ở đây lấy tạm số đã chụp.
    final held = stay.occupiedUntil;
    final until = held != null && held.isAfter(stay.endsAt)
        ? out.add(held.difference(stay.endsAt))
        : out;
    return _staysIn(room)
        .where((s) => s.id != stay.id)
        .where(
          (s) =>
              s.status == StayStatus.reserved ||
              s.status == StayStatus.checkedIn ||
              s.status == StayStatus.checkedOut,
        )
        .every((s) {
          final start = s.checkedInAt ?? s.startsAt;
          // Máy chủ cũ chưa trả `occupiedUntil` thì không biết phút dọn.
          final left = s.checkedOutAt;
          final end =
              s.occupiedUntil ??
              (left != null && left.isBefore(s.endsAt) ? left : s.endsAt);
          return !from.isBefore(end) || !start.isBefore(until);
        });
  }

  /// Phòng chọn được cho "Khách đã ở xong" ([canCompleteMissedStay]), cùng hạng đứng
  /// trước. Như ràng buộc chống trùng: [vào, ra + phút dọn) của đơn không chồng lượt khác;
  /// thêm như máy chủ: không chồng lúc khách khác thật sự ở trong phòng (ra muộn hơn giờ
  /// hẹn, hoặc còn đang ở). Chỉ xét đơn đã tải; máy chủ kiểm lại.
  List<Room> roomsForStayed(Stay stay) {
    final held = stay.occupiedUntil;
    final until = held != null && held.isAfter(stay.endsAt)
        ? held
        : stay.endsAt;
    bool free(Room room) =>
        room.active &&
        _staysIn(room)
            .where((s) => s.id != stay.id)
            .where(
              (s) =>
                  s.status == StayStatus.reserved ||
                  s.status == StayStatus.checkedIn ||
                  s.status == StayStatus.checkedOut,
            )
            .every((s) {
              final start = s.checkedInAt ?? s.startsAt;
              final left = s.checkedOutAt;
              final end =
                  s.occupiedUntil ??
                  (left != null && left.isBefore(s.endsAt) ? left : s.endsAt);
              final planned =
                  !stay.startsAt.isBefore(end) || !start.isBefore(until);
              final arrived = s.checkedInAt;
              final stayedUntil = left ?? now;
              final actual =
                  arrived == null ||
                  !arrived.isBefore(stay.endsAt) ||
                  !stayedUntil.isAfter(stay.startsAt);
              return planned && actual;
            });
    final rooms = _rooms.where(free).toList();
    return [
      ...rooms.where((r) => r.type == stay.type),
      ...rooms.where((r) => r.type != stay.type),
    ];
  }

  bool _confirmed(Stay stay) =>
      bookingOf(stay).status == BookingStatus.confirmed;

  /// "Khách đã ở xong" (câu 98: A): lượt chưa chốt của đơn đã xác nhận, giờ ra đã qua mà quầy
  /// quên nhận phòng. Chỉ chủ, quản lý (như `Staff.canCompleteMissedStays`,
  /// `StaffPolicy.completeMissedStays`). Lượt đã chốt không đến hay đơn đã huỷ thì không.
  bool canCompleteMissedStay(Stay stay) {
    final role = this.role?.call();
    return (role == 'owner' || role == 'manager') &&
        stay.status == StayStatus.reserved &&
        !stay.endsAt.isAfter(now) &&
        _confirmed(stay);
  }

  /// Gửi "Khách đã ở xong" cho [stay] ở phòng [room]. [reason] bắt buộc, ghi vào nhật ký.
  /// Giờ vào/ra máy chủ lấy theo đơn; kỳ đã qua thì máy chủ báo
  /// [settlementPeriodEnded], gửi lại kèm [confirmEndedPeriod].
  Future<void> completeMissedStay(
    Stay stay,
    Room room, {
    required String reason,
    bool confirmEndedPeriod = false,
  }) async {
    final text = reason.trim();
    if (text.isEmpty) {
      throw const FrontDeskException('Phải ghi lý do.');
    }
    if (text.length > amendReasonMaxLength) {
      throw const FrontDeskException(
        'Lý do dài quá $amendReasonMaxLength ký tự.',
      );
    }
    await _act(
      () => api.completeStay(
        stay.id,
        roomId: room.id,
        reason: text,
        confirmEndedPeriod: confirmEndedPeriod,
      ),
    );
  }

  bool canAssign(Stay stay) =>
      stay.status == StayStatus.reserved && _confirmed(stay);

  /// Khách đến muộn vẫn nhận được phòng sau khi đã ghi "không đến".
  bool canCheckIn(Stay stay) =>
      (stay.status == StayStatus.reserved ||
          stay.status == StayStatus.noShow) &&
      stay.endsAt.isAfter(now) &&
      _confirmed(stay);

  bool canMarkNoShow(Stay stay) =>
      canAssign(stay) && now.isAfter(stay.startsAt);

  bool canExtend(Stay stay) =>
      stay.status == StayStatus.checkedIn && stay.stayType == StayType.hour;

  /// Lượt đã chốt (đang ở, đã trả, không đến): sửa được giờ vào/ra dự kiến, phải
  /// ghi lý do. Lượt chưa chốt dùng xếp phòng, nhận phòng, gia hạn. Quyền
  /// `editClosedBookings` trùng `operateBookings` (mọi vai trò trừ kế toán) như các
  /// nút khác ở đây; máy chủ kiểm.
  bool canAmend(Stay stay) => switch (stay.status) {
    StayStatus.checkedIn || StayStatus.checkedOut || StayStatus.noShow => true,
    StayStatus.reserved || StayStatus.cancelled => false,
  };

  /// Đơn khách đang giữ trên app Khách (`direct`) thì chỉ khách xác nhận được.
  bool canConfirm(Booking booking) =>
      booking.status == BookingStatus.held && booking.channelCode != 'direct';

  /// Đơn đã xác nhận, kênh có cấp mã (theo danh sách kênh đã tải) mà đơn chưa có mã:
  /// lễ tân bổ sung được. Chưa biết kênh có mã hay không thì không hiện.
  bool canAddExternalCode(Booking booking) =>
      booking.status == BookingStatus.confirmed &&
      booking.externalCode == null &&
      channelHasExternalCode(booking) == true;

  /// Đánh dấu hoặc bỏ đánh dấu đơn không hoàn tiền (backend
  /// `StaffPolicy.markNonRefundable`: chủ, quản lý, lễ tân). Chỉ đơn đã xác nhận, hoặc đã huỷ
  /// sau khi xác nhận; không có đơn app Khách (`direct`) và khách tại quầy (`walk_in`).
  /// Đơn đã đánh dấu thì bỏ được cả khi Chủ đã tắt kênh. Máy chủ kiểm lại.
  bool canMarkNonRefundable(Booking booking) {
    final code = booking.channelCode;
    if (!_mayMarkNonRefundable(code)) return false;
    if (!booking.nonRefundable && !canMarkNonRefundableChannel(code)) {
      return false;
    }
    return switch (booking.status) {
      BookingStatus.confirmed => true,
      BookingStatus.cancelled => booking.confirmedAt != null,
      BookingStatus.held || BookingStatus.expired => false,
    };
  }

  /// Vai trò và kênh được đánh dấu không hoàn tiền: không có `direct`, `walk_in` và kênh
  /// Chủ đã tắt trong Cài đặt khách sạn. Màn nhập đơn kênh dùng để hiện ô đánh dấu ngay
  /// lúc nhập. Kênh không có trong danh sách đã tải thì chưa biết, vẫn cho: máy chủ kiểm.
  bool canMarkNonRefundableChannel(String? channelCode) =>
      _mayMarkNonRefundable(channelCode) &&
      (_channels
              ?.where((c) => c.code == channelCode)
              .firstOrNull
              ?.nonRefundableAllowed ??
          true);

  bool _mayMarkNonRefundable(String? channelCode) {
    final role = this.role?.call();
    if (role != 'owner' && role != 'manager' && role != 'receptionist') {
      return false;
    }
    return channelCode != 'direct' && channelCode != 'walk_in';
  }

  Future<void> setNonRefundable(
    Booking booking,
    bool nonRefundable, {
    bool confirmEndedPeriod = false,
  }) => _act(
    () => api.setNonRefundable(
      booking.id,
      nonRefundable,
      confirmEndedPeriod: confirmEndedPeriod,
    ),
  );

  /// Như [setNonRefundable] nhưng theo mã đơn, cho đơn vừa xác nhận ở màn nhập đơn
  /// kênh (có thể chưa có trong danh sách đã tải). Gửi lại an toàn: máy chủ gặp
  /// đúng giá trị đang có thì coi là xong.
  Future<void> markNonRefundable(String bookingId, bool nonRefundable) =>
      _act(() => api.setNonRefundable(bookingId, nonRefundable));

  /// Khách đã nhận phòng thì không huỷ được.
  bool canCancel(Booking booking) =>
      (booking.status == BookingStatus.held ||
          booking.status == BookingStatus.confirmed) &&
      booking.stays.every(
        (s) => s.status == StayStatus.reserved || s.status == StayStatus.noShow,
      );

  /// Giờ ra mới khi thêm giờ: thêm số giờ tròn ít nhất để vượt qua bây giờ,
  /// vì máy chủ không nhận giờ ra đã qua.
  DateTime extensionEnd(Stay stay) {
    var end = stay.endsAt.add(const Duration(hours: 1));
    while (!end.isAfter(now)) {
      end = end.add(const Duration(hours: 1));
    }
    return end;
  }

  /// Giờ ra mặc định của khách vào ngay. Qua đêm và theo ngày trả lúc 12:00.
  DateTime walkInEnd(StayType type, {int hours = 2}) =>
      stayEnd(type, now, hours: hours);

  /// Giờ ra mặc định khi vào lúc [start], cùng cách tính với khách vãng lai.
  /// Theo ngày ở [nights] đêm, trả lúc 12:00.
  DateTime stayEnd(
    StayType type,
    DateTime start, {
    int hours = 2,
    int nights = 1,
  }) {
    if (type == StayType.hour) return start.add(Duration(hours: hours));
    final switchHour = type == StayType.night ? 12 : 6;
    var days = start.hour < switchHour ? 0 : 1;
    if (type == StayType.day) days += nights - 1;
    return DateTime.utc(start.year, start.month, start.day + days, 12);
  }

  /// Lưới tồn phòng theo block 30 phút. Máy chủ tính, app chỉ vẽ.
  Future<List<RoomTypeInventory>> inventory(
    DateTime startsAt,
    DateTime endsAt,
  ) async {
    try {
      return await api.inventory(startsAt, endsAt);
    } catch (error) {
      throw FrontDeskException(_describe(error));
    }
  }

  /// Số phòng còn bán được của từng hạng, máy chủ tính.
  Future<List<RoomTypeAvailability>> availability(
    DateTime startsAt,
    DateTime endsAt,
  ) async {
    try {
      return await api.availability(startsAt, endsAt);
    } catch (error) {
      throw FrontDeskException(_describe(error));
    }
  }

  /// Bước 1 của nhập đơn kênh: giữ chỗ một đơn, mỗi phần tử
  /// [roomTypeIds] là một phòng. Máy chủ giữ đủ mọi phòng hoặc không giữ phòng nào.
  ///
  /// Mất mạng thì không biết máy chủ đã giữ chưa. App không tự đoán đơn nào là của
  /// mình (quầy khác có thể vừa nhập đơn giống hệt): báo lễ tân xem danh sách. Giữ chỗ
  /// thừa (nếu có) tự hết hạn sau 10 phút.
  Future<HeldBooking> holdChannelBooking({
    required SaleChannel channel,
    required List<String> roomTypeIds,
    required StayType stayType,
    required DateTime startsAt,
    required DateTime endsAt,
    String nickname = '',
  }) async {
    final name = nickname.trim();
    HeldBooking? held;
    await _act(() async {
      held = await api.hold(
        channelCode: channel.code,
        roomTypeIds: roomTypeIds,
        stayType: stayType,
        startsAt: startsAt,
        endsAt: endsAt,
        nickname: name.isEmpty ? null : name,
      );
    });
    return held!;
  }

  /// Bước 2: xác nhận giữ chỗ, kèm mã đơn của kênh nếu có. Gửi lại an toàn: máy chủ
  /// coi đơn đã xác nhận với cùng mã là thành công.
  Future<void> confirmHeld(String bookingId, {String externalCode = ''}) {
    final code = externalCode.trim();
    return _act(
      () => api.confirm(bookingId, externalCode: code.isEmpty ? null : code),
    );
  }

  /// Bỏ giữ chỗ để nhả phòng ngay, không chờ 10 phút. Máy chủ chỉ huỷ khi đơn còn đang
  /// giữ (`POST /bookings/:id/release-hold`), đơn đã xác nhận thì giữ nguyên.
  /// Trả về trạng thái máy chủ báo; `null` là không biết (lỗi mạng hay lỗi khác), khi
  /// đó giữ chỗ tự hết hạn.
  Future<BookingStatus?> releaseHold(String bookingId) async {
    BookingStatus? status;
    try {
      status = await api.releaseHold(bookingId);
    } catch (_) {
      // Không biết kết quả: không đoán.
    }
    await refresh();
    return status;
  }

  /// Khách vãng lai: tạo đơn tại quầy và nhận phòng luôn.
  Future<void> walkIn(
    Room room, {
    required StayType stayType,
    int hours = 2,
    String nickname = '',
  }) async {
    final name = nickname.trim();
    final endsAt = walkInEnd(stayType, hours: hours);
    try {
      await _act(
        () => api.walkIn(
          roomId: room.id,
          stayType: stayType,
          endsAt: endsAt,
          nickname: name.isEmpty ? null : name,
        ),
      );
    } on FrontDeskException catch (error) {
      if (error.errorCode != 'sold_out') rethrow;
      throw FrontDeskException(
        '${error.message}${_waitingForRoom(room.type, endsAt)}',
        errorCode: error.errorCode,
      );
    }
  }

  /// Ô phòng còn "Trống" mà máy chủ báo hết: thường do đơn cùng hạng chưa xếp phòng, sơ đồ
  /// không vẽ các đơn đó. Máy chủ tính cả phút dọn rồi làm tròn ra khối 30 phút, nên đơn sát
  /// giờ cũng chiếm phòng. Phút dọn của khách sắp vào lấy theo phút dọn đã chụp ở lượt kia.
  String _waitingForRoom(RoomType type, DateTime until) {
    const block = 30 * Duration.millisecondsPerMinute;
    int from(DateTime at) => at.millisecondsSinceEpoch ~/ block;
    int to(DateTime at) => (at.millisecondsSinceEpoch + block - 1) ~/ block;
    var held = 0;
    var confirmed = 0;
    for (final booking in _bookings) {
      for (final stay in booking.stays) {
        final busyUntil = stay.occupiedUntil ?? stay.endsAt;
        final cleaning = busyUntil.difference(stay.endsAt);
        if (stay.type != type ||
            stay.roomId != null ||
            stay.status != StayStatus.reserved ||
            from(stay.startsAt) >= to(until.add(cleaning)) ||
            to(busyUntil) <= from(now)) {
          continue;
        }
        if (booking.status == BookingStatus.held) held++;
        if (booking.status == BookingStatus.confirmed) confirmed++;
      }
    }
    return [
      if (confirmed > 0)
        '\nCó thể do $confirmed lượt đã đặt hạng này trùng hoặc sát giờ, chưa xếp phòng.',
      if (held > 0)
        '\nCó thể do $held lượt đang giữ chỗ hạng này (tối đa 10 phút). Không '
            'ai xác nhận thì phòng tự mở lại.',
    ].join();
  }

  Future<void> confirm(Booking booking, {String externalCode = ''}) {
    final code = externalCode.trim();
    return _act(
      () => api.confirm(booking.id, externalCode: code.isEmpty ? null : code),
    );
  }

  /// Mã rỗng thì không gửi.
  Future<void> addExternalCode(Booking booking, String externalCode) {
    final code = externalCode.trim();
    if (code.isEmpty) {
      throw const FrontDeskException('Hãy nhập mã đơn của kênh.');
    }
    return _act(() => api.addExternalCode(booking.id, code));
  }

  Future<void> cancel(
    Booking booking, {
    CancelledBy? by,
    bool confirmEndedPeriod = false,
  }) => _act(
    () =>
        api.cancel(booking.id, by: by, confirmEndedPeriod: confirmEndedPeriod),
  );

  /// Hỏi "Ai huỷ?" khi huỷ đơn đã xác nhận của kênh bán. Đơn app Khách và khách tại quầy
  /// không có công nợ kênh nên không hỏi.
  bool asksCancelledBy(Booking booking) =>
      booking.status == BookingStatus.confirmed &&
      booking.channelCode != null &&
      booking.channelCode != 'direct' &&
      booking.channelCode != 'walk_in';

  /// Sửa được bên huỷ của đơn đã huỷ (cùng quyền và kênh với đánh dấu không hoàn tiền).
  bool canSetCancelledBy(Booking booking) =>
      booking.status == BookingStatus.cancelled &&
      booking.confirmedAt != null &&
      _mayMarkNonRefundable(booking.channelCode);

  Future<void> setCancelledBy(
    Booking booking,
    CancelledBy by, {
    bool confirmEndedPeriod = false,
  }) => _act(
    () => api.setCancelledBy(
      booking.id,
      by,
      confirmEndedPeriod: confirmEndedPeriod,
    ),
  );

  /// Phòng gợi ý cho lượt chưa xếp phòng: khách cùng tên đang hoặc sắp ở.
  /// Chỉ giữ phòng còn xếp được theo [roomsFor]. Không tải được thì không gợi ý,
  /// vì đây chỉ là gợi ý.
  Future<Set<String>> suggestedRoomIds(
    Stay stay, {
    required bool forCheckIn,
  }) async {
    if (stay.roomId != null || stay.status != StayStatus.reserved) return {};
    final List<String> ids;
    try {
      ids = await api.suggestedRoomIds(stay.id);
    } on ApiException {
      return {};
    }
    final free = {
      for (final room in roomsFor(stay, forCheckIn: forCheckIn)) room.id,
    };
    return ids.where(free.contains).toSet();
  }

  Future<void> assignRoom(Stay stay, Room room) =>
      _act(() => api.assign(stay.id, room.id));

  Future<void> checkIn(Stay stay, Room room) =>
      _act(() => api.checkIn(stay.id, room.id));

  /// Trả phòng. `true`: phải dọn gấp (câu 103: A), máy chủ vẫn đã trả phòng.
  Future<bool> checkOut(Stay stay) async {
    var rush = false;
    await _act(() async => rush = await api.checkOut(stay.id));
    return rush;
  }

  Future<void> moveRoom(Stay stay, Room room) =>
      _act(() => api.move(stay.id, room.id));

  /// [endsAt] là giờ ra mới, gửi lại cũng không cộng hai lần.
  Future<void> extend(Stay stay, DateTime endsAt) =>
      _act(() => api.extend(stay.id, endsAt));

  Future<void> markNoShow(Stay stay) => _act(() => api.markNoShow(stay.id));

  /// Độ dài tối đa của lý do sửa lượt đã chốt, như máy chủ.
  static const amendReasonMaxLength = 500;

  /// Sửa giờ vào/ra dự kiến của lượt đã chốt [stay], so với giờ trong [stay]: chỉ
  /// gửi giờ đã đổi. [reason] bắt buộc, ghi vào nhật ký.
  ///
  /// Giờ gửi đi là giờ tuyệt đối nên gửi lại không đổi hai lần. Các luật còn lại
  /// (khách đang ở thì giờ ra phải sau bây giờ, trùng phòng, hết hạng) máy chủ kiểm.
  Future<void> amendStay(
    Stay stay, {
    required String reason,
    required DateTime startsAt,
    required DateTime endsAt,
    bool confirmEndedPeriod = false,
  }) async {
    final text = reason.trim();
    if (text.isEmpty) {
      throw const FrontDeskException('Phải ghi lý do sửa.');
    }
    if (text.length > amendReasonMaxLength) {
      throw const FrontDeskException(
        'Lý do dài quá $amendReasonMaxLength ký tự.',
      );
    }
    final newStart = startsAt.isAtSameMomentAs(stay.startsAt) ? null : startsAt;
    final newEnd = endsAt.isAtSameMomentAs(stay.endsAt) ? null : endsAt;
    if (newStart == null && newEnd == null) {
      throw const FrontDeskException('Giờ vào và giờ ra chưa đổi.');
    }
    if (!endsAt.isAfter(startsAt)) {
      throw const FrontDeskException('Giờ ra phải sau giờ vào.');
    }
    await _act(
      () => api.amend(
        stay.id,
        reason: text,
        startsAt: newStart,
        endsAt: newEnd,
        confirmEndedPeriod: confirmEndedPeriod,
      ),
    );
  }

  Future<void> _act(Future<void> Function() work) =>
      untilDone(() => _send(work));

  Future<void> _send(Future<void> Function() work) async {
    if (_busy) throw const FrontDeskException('Đang gửi thao tác trước.');
    _busy = true;
    notifyListeners();
    try {
      await work();
    } on ApiException catch (error) {
      throw FrontDeskException(
        error.outcomeUnknown
            ? '${error.message}\nChưa rõ thao tác đã được ghi hay chưa, '
                  'hãy xem lại danh sách trước khi bấm lại.'
            : error.message,
        outcomeUnknown: error.outcomeUnknown,
        errorCode: error.errorCode,
      );
    } finally {
      // Lỗi cũng tải lại: thường là do màn hình đang cũ. Chỉ chờ phòng và đơn:
      // kênh bán hay trạng thái tin nhắn chậm không được giữ nút khoá.
      if (!_disposed) {
        unawaited(_refreshChannels());
        unawaited(_refreshAlertStatus());
      }
      await (_refreshDesk(), _refreshOpened()).wait;
      _busy = false;
      notifyListeners();
    }
  }

  @override
  void notifyListeners() {
    // Đăng xuất giữa lúc đang gọi API.
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
