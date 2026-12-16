import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'front_desk_api.dart';
import 'models.dart';

enum RoomState { free, awaiting, occupied, overdue, inactive }

/// Thao tác không làm được. [message] hiển thị thẳng cho lễ tân.
class FrontDeskException implements Exception {
  const FrontDeskException(this.message);
  final String message;
}

/// Trạng thái quầy lễ tân, đọc từ máy chủ.
///
/// Mọi thao tác gửi lên máy chủ rồi tải lại; PostgreSQL là nơi chặn trùng. Các
/// kiểm tra ở đây chỉ để ẩn nút và lọc phòng cho đúng.
class FrontDeskStore extends ChangeNotifier {
  FrontDeskStore(this.api, {this.clock = DateTime.now});

  final FrontDeskApi api;
  final DateTime Function() clock;

  List<Room> _rooms = const [];
  List<Booking> _bookings = const [];

  /// Máy chủ đã trả 200 cho "Nhận đơn". Tải lại có hỏng cũng không reo tiếp.
  final Set<String> _acknowledged = {};
  int _refreshSequence = 0;
  int _appliedSequence = 0;
  bool _disposed = false;
  bool _busy = false;
  DateTime? _loadedAt;
  String? _loadError;
  List<SaleChannel>? _channels;
  int _channelSequence = 0;
  int _appliedChannelSequence = 0;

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

  /// Đang gửi một thao tác, khoá nút để không gửi hai lần.
  bool get busy => _busy;

  Booking? booking(String id) => _bookings.where((b) => b.id == id).firstOrNull;

  Future<void> refresh() async {
    if (_disposed) return;
    final sequence = ++_refreshSequence;
    // Tải riêng: danh sách kênh hỏng không được làm hỏng sơ đồ phòng và danh sách đơn.
    final channels = _refreshChannels();
    try {
      final (rooms, bookings) = await (
        api.rooms(),
        api.bookings(
          now.subtract(const Duration(days: 1)),
          // Máy chủ cho tối đa 366 ngày một lần hỏi.
          now.add(const Duration(days: 360)),
        ),
      ).wait;
      // Lần tải cũ về muộn không được đè lên lần mới. Nhưng không bỏ lần này chỉ vì
      // đã có lần sau đang chạy: tin dồn dập trên mạng chậm thì sẽ không bao giờ hiện.
      if (_disposed || sequence < _appliedSequence) return;
      _appliedSequence = sequence;
      _rooms = rooms;
      _bookings = bookings.where((b) => b.stays.isNotEmpty).toList();
      _loadedAt = now;
      _loadError = null;
    } catch (error) {
      if (_disposed || sequence < _appliedSequence) return;
      _appliedSequence = sequence;
      _loadError = _describe(error);
    }
    notifyListeners();
    await channels;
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

  /// Đơn chờ nhận, chờ lâu nhất đứng đầu.
  List<Booking> get newBookings =>
      _bookings.where(isNew).toList()
        ..sort((a, b) => a.waitingSince!.compareTo(b.waitingSince!));

  /// Máy chủ quyết định, nên đơn tới lúc mất mạng hay trước khi mở app vẫn reo.
  bool isNew(Booking booking) =>
      booking.awaitingAck && !_acknowledged.contains(booking.id);

  Future<void> acknowledge(Booking booking) => _act(() async {
    await api.acknowledge(booking.id);
    _acknowledged.add(booking.id);
  });

  Iterable<Stay> _staysIn(Room room) =>
      _bookings.expand((b) => b.stays).where((s) => s.roomId == room.id);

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
    return next != null && !next.startsAt.isAfter(now)
        ? RoomState.awaiting
        : RoomState.free;
  }

  Booking bookingOf(Stay stay) =>
      _bookings.firstWhere((b) => b.stays.any((s) => s.id == stay.id));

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
    // Đến sớm thì chiếm phòng từ lúc đến. Chuyển phòng thì tính từ bây giờ.
    // Khoảng giờ dạng [vào, ra).
    final from = moving || (forCheckIn && now.isBefore(stay.startsAt))
        ? now
        : stay.startsAt;
    // Khách đang quá giờ vẫn đang ở, nên phòng mới phải trống ngay lúc này.
    final until = moving && !stay.endsAt.isAfter(now)
        ? now.add(const Duration(minutes: 1))
        : stay.endsAt;
    return _staysIn(room)
        .where((s) => s.id != stay.id)
        .where(
          (s) =>
              s.status == StayStatus.reserved ||
              s.status == StayStatus.checkedIn,
        )
        .every((s) {
          final arrived = s.checkedInAt;
          final start = arrived != null && arrived.isBefore(s.startsAt)
              ? arrived
              : s.startsAt;
          return !from.isBefore(s.endsAt) || !start.isBefore(until);
        });
  }

  bool _confirmed(Stay stay) =>
      bookingOf(stay).status == BookingStatus.confirmed;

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

  bool canConfirm(Booking booking) => booking.status == BookingStatus.held;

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
  DateTime walkInEnd(StayType type, {int hours = 2}) {
    if (type == StayType.hour) return now.add(Duration(hours: hours));
    final switchHour = type == StayType.night ? 12 : 6;
    final days = now.hour < switchHour ? 0 : 1;
    return DateTime(now.year, now.month, now.day + days, 12);
  }

  /// Khách vãng lai: tạo đơn tại quầy và nhận phòng luôn.
  Future<void> walkIn(
    Room room, {
    required StayType stayType,
    int hours = 2,
    String nickname = '',
  }) {
    final name = nickname.trim();
    return _act(
      () => api.walkIn(
        roomId: room.id,
        stayType: stayType,
        endsAt: walkInEnd(stayType, hours: hours),
        nickname: name.isEmpty ? null : name,
      ),
    );
  }

  Future<void> confirm(Booking booking, {String externalCode = ''}) {
    final code = externalCode.trim();
    return _act(
      () => api.confirm(booking.id, externalCode: code.isEmpty ? null : code),
    );
  }

  Future<void> cancel(Booking booking) => _act(() => api.cancel(booking.id));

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

  Future<void> checkOut(Stay stay) => _act(() => api.checkOut(stay.id));

  Future<void> moveRoom(Stay stay, Room room) =>
      _act(() => api.move(stay.id, room.id));

  /// [endsAt] là giờ ra mới, gửi lại cũng không cộng hai lần.
  Future<void> extend(Stay stay, DateTime endsAt) =>
      _act(() => api.extend(stay.id, endsAt));

  Future<void> markNoShow(Stay stay) => _act(() => api.markNoShow(stay.id));

  Future<void> _act(Future<void> Function() work) async {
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
      );
    } finally {
      // Lỗi cũng tải lại: thường là do màn hình đang cũ.
      await refresh();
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
