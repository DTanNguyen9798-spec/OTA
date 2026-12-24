import 'dart:async';

import '../../core/clock.dart';
import '../../core/hotel_time.dart';
import '../../domain/exceptions.dart';
import '../../domain/models.dart';
import '../../domain/nickname.dart';
import '../../domain/stay_window.dart';
import '../booking_repository.dart';
import 'api_client.dart';

/// Bản nối backend (`/public/...`, xem "API cho khách" trong
/// docs/nghiep-vu-khach-san.md).
///
/// Không ghi log. Mã máy chỉ đi trong header của [ApiClient], biệt danh chỉ đi
/// trong thân lời gọi xác nhận; lỗi ném ra không kèm hai thứ này.
class ApiBookingRepository implements BookingRepository {
  ApiBookingRepository({required this.api, required this.clock});

  final ApiClient api;
  final Clock clock;
  final _changes = StreamController<void>.broadcast();

  /// Giữ chỗ đã gửi xác nhận mà chưa chắc là thất bại. Không bao giờ nhả những
  /// chỗ này: đơn có thể đã thành mà phản hồi bị mất. Máy chủ cũng bỏ qua lệnh
  /// nhả chỗ đã thành đơn; đây là lớp chặn thứ hai.
  final Set<String> _confirming = {};

  @override
  Stream<void> get changes => _changes.stream;

  @override
  bool get isSample => false;

  @override
  Future<List<Area>> areas() async {
    final body = await api.get('/public/areas');
    return _parse(
      () => [
        for (final a in _list(body))
          Area(id: _str(a, 'id'), name: _str(a, 'name')),
      ],
    );
  }

  /// Quy tắc của các khách sạn đã tải, để [searchRules] lấy mức rộng nhất.
  final Map<String, BookingRules> _rules = {};

  /// Mức mặc định lấy từ `GET /public/rules`, nhớ sau lần đầu thành công. Lỗi
  /// mạng hoặc backend cũ chưa có route: dùng `BookingRules()` trong app (trùng
  /// `DEFAULT_BOOKING_RULES` của backend) và thử lại lần sau.
  BookingRules? _defaults;

  /// Mức rộng nhất trong các khách sạn đã tải, không thấp hơn mức mặc định.
  @override
  Future<BookingRules> searchRules() async {
    if (_defaults == null) {
      try {
        final r = _map(await api.get('/public/rules'));
        const fallback = BookingRules();
        final maxHours = _int(r, 'maxHours') ?? fallback.maxHours;
        final bookableDays = _int(r, 'bookableDays') ?? fallback.bookableDays;
        final lastStart =
            _int(r, 'dayLastStartHour') ?? fallback.dayLastStartHour;
        // Giá trị ngoài khoảng hợp lý làm hỏng ô chọn giờ: dùng mức mặc định.
        final ok =
            maxHours >= 1 &&
            maxHours <= 24 &&
            bookableDays >= 1 &&
            bookableDays <= 90 &&
            lastStart >= 1 &&
            lastStart <= 47;
        _defaults = ok
            ? BookingRules(
                maxHours: maxHours,
                bookableDays: bookableDays,
                dayLastStartHour: lastStart,
              )
            : fallback;
      } catch (_) {
        // Giữ mức ghi cứng trong app.
      }
    }
    return BookingRules.widest(
      _rules.values,
      base: _defaults ?? const BookingRules(),
    );
  }

  /// Gửi kèm mã máy (không bắt buộc) để phòng chính máy này đang giữ không hiện là hết.
  @override
  Future<List<HotelListing>> searchHotels({
    required String areaId,
    required StayWindow window,
  }) async {
    final body = await _catalog(
      () => api.get(
        '/public/hotels',
        query: {'areaId': areaId, ..._windowQuery(window)},
        identifyIfPossible: true,
      ),
    );
    final list = _parse(() => [for (final h in _list(body)) _listing(h)]);
    for (final l in list) {
      _rules[l.hotel.id] = l.hotel.rules;
    }
    return list;
  }

  @override
  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  }) async {
    final body = await _catalog(
      () => api.get(
        '/public/hotels/${Uri.encodeComponent(hotelId)}/offers',
        query: _windowQuery(window),
        identifyIfPossible: true,
      ),
    );
    return _parse(() => [for (final o in _list(body)) _offer(o)]);
  }

  /// Máy chủ trả lại đúng chỗ cũ khi giữ lại cùng phòng, cùng giờ, nên một mã có thể
  /// được nhiều màn cầm. Chỉ nhả khi màn cuối cùng thôi giữ; giữ và nhả không chạy
  /// chồng nhau, để lệnh nhả đến muộn không huỷ chỗ vừa giữ lại.
  final Map<String, int> _holders = {};
  final Set<Future<void>> _creating = {};
  final Set<Future<void>> _deleting = {};

  static Future<void> _settled(Set<Future<void>> running) async {
    while (running.isNotEmpty) {
      await running.first;
    }
  }

  /// Chạy [call], nằm trong [running] tới khi xong (kể cả khi lỗi).
  static Future<T> _track<T>(
    Set<Future<void>> running,
    Future<T> Function() call,
  ) async {
    final done = Completer<void>();
    running.add(done.future);
    try {
      return await call();
    } finally {
      running.remove(done.future);
      done.complete();
    }
  }

  @override
  Future<Hold> createHold({
    required Hotel hotel,
    required RoomType roomType,
    required StayWindow window,
  }) async {
    await _settled(_deleting);
    return _track(_creating, () async {
      final hold = await _createHold(hotel, roomType, window);
      _holders.update(hold.id, (n) => n + 1, ifAbsent: () => 1);
      return hold;
    });
  }

  Future<Hold> _createHold(
    Hotel hotel,
    RoomType roomType,
    StayWindow window,
  ) async {
    final Object? body;
    try {
      body = await api.post(
        '/public/holds',
        identify: true,
        body: {
          'hotelId': hotel.id,
          'roomTypeId': roomType.id,
          ..._windowQuery(window),
        },
      );
    } on ServerException catch (e) {
      throw _translate(e);
    }
    // Đếm ngược theo đồng hồ máy chủ: thời gian còn lại = expiresAt - serverTime,
    // tính từ lúc nhận phản hồi. Giờ máy khách lệch cũng không sai.
    final received = clock();
    return _parse(() {
      final map = _map(body);
      final expiresAt = _time(map, 'expiresAt');
      final serverTime = _time(map, 'serverTime');
      final localExpiry = received.add(expiresAt.difference(serverTime));
      return Hold(
        id: _str(map, 'holdId'),
        hotelName: hotel.name,
        areaName: hotel.areaName,
        place: hotel.place,
        roomType: roomType,
        window: window,
        price: _int(map, 'priceVnd'),
        createdAt: localExpiry.subtract(holdDuration),
        expiresAt: localExpiry,
      );
    });
  }

  @override
  Future<void> releaseHold(String holdId) async {
    await _settled(_creating);
    final others = (_holders[holdId] ?? 1) - 1;
    if (others > 0) {
      _holders[holdId] = others;
      return;
    }
    _holders.remove(holdId);
    if (_confirming.contains(holdId)) return;
    await _track(_deleting, () async {
      try {
        await api.delete('/public/holds/${_id(holdId)}', identify: true);
      } on ServerException catch (e) {
        // Không có (hoặc của máy khác) thì coi như đã nhả.
        if (e.statusCode == 404) return;
        rethrow;
      }
    });
  }

  @override
  Future<Booking> confirmHold({
    required String holdId,
    required String nickname,
  }) async {
    final error = validateNickname(nickname);
    if (error != null) throw InvalidNicknameException(error);
    // add trả false: lần trước chưa rõ kết quả, đơn có thể đã thành từ lần đó.
    final wasUnsure = !_confirming.add(holdId);
    final Object? body;
    try {
      body = await api.post(
        '/public/holds/${_id(holdId)}/confirm',
        identify: true,
        body: {'nickname': nickname.trim()},
      );
    } on BookingException catch (e) {
      if (outcomeUnknown(e)) {
        // Không biết đơn đã thành hay chưa: giữ trong [_confirming], báo danh
        // sách tải lại. Khách bấm lại xác nhận vẫn chỉ ra một đơn.
        _changes.add(null);
        rethrow;
      }
      final error = e is ServerException
          ? _translate(e, notFound: const HoldExpiredException())
          : e;
      // 4xx: lần này chắc chắn chưa thành đơn. Còn lần trước chưa rõ thì chỉ câu trả
      // lời về chính chỗ giữ mới kết luận được; 429 hay 403 giữa đường thì không.
      if (!wasUnsure || error is HoldExpiredException) {
        _confirming.remove(holdId);
      }
      throw error;
    }
    try {
      return _parse<Booking>(() => _booking(body));
    } finally {
      // Đơn đã thành kể cả khi phản hồi đọc không được.
      _changes.add(null);
    }
  }

  /// Đơn sai dạng thì bỏ qua, không làm hỏng cả danh sách.
  @override
  Future<List<Booking>> bookings() async {
    final body = await api.get('/public/bookings', identify: true);
    final raw = _parse(() => _list(body));
    final result = <Booking>[];
    for (final b in raw) {
      try {
        result.add(_parse(() => _booking(b)));
      } on ServerException {
        continue;
      }
    }
    return result;
  }

  @override
  Future<Booking> cancelBooking(String bookingId) async {
    final Object? body;
    try {
      body = await api.post(
        '/public/bookings/${_id(bookingId)}/cancel',
        identify: true,
      );
    } on BookingException catch (e) {
      if (outcomeUnknown(e)) {
        _changes.add(null);
        rethrow;
      }
      // Bị từ chối nghĩa là đơn ở máy chủ đã khác bản đang hiện.
      _changes.add(null);
      if (e is ServerException) {
        throw _translate(e, notFound: const BookingNotFoundException());
      }
      rethrow;
    }
    try {
      return _parse<Booking>(() => _booking(body));
    } finally {
      _changes.add(null);
    }
  }

  Future<Object?> _catalog(Future<Object?> Function() call) async {
    try {
      return await call();
    } on ServerException catch (e) {
      throw _translate(e);
    }
  }

  /// `errorCode` của backend sang lỗi của app. [notFound]: lỗi thay cho 404
  /// không có mã (đơn hoặc giữ chỗ không có, hay thuộc máy khác).
  static BookingException _translate(
    ServerException e, {
    BookingException? notFound,
  }) {
    switch (e.errorCode) {
      case 'sold_out':
        return const SoldOutException();
      case 'invalid_window':
        return const InvalidWindowException();
      case 'hold_expired':
        return const HoldExpiredException();
      case 'invalid_nickname':
        return InvalidNicknameException(e.message);
      case 'not_cancellable':
        return const BookingNotCancellableException();
      case 'hotel_not_found':
        return const HotelNotFoundException();
      case 'booking_restricted':
        return const BookingRestrictedException();
      case 'verification_required':
        return _verificationRequired(e.verification);
      case 'verification_unavailable':
        return const VerificationUnavailableException();
    }
    if (e.statusCode == 404 && notFound != null) return notFound;
    return e;
  }

  /// `verification: { kind: 'otp' }` hoặc `{ kind: 'deposit', amountVnd }`.
  /// Thiếu hoặc lạ thì vẫn báo cần xác thực, không làm hỏng lỗi.
  static VerificationRequiredException _verificationRequired(Object? raw) {
    final map = raw is Map ? raw : const <String, Object?>{};
    final amount = map['amountVnd'];
    return switch (map['kind']) {
      'otp' => VerificationRequiredException(VerificationKind.otp),
      'deposit' => VerificationRequiredException(
        VerificationKind.deposit,
        amount is num ? amount.toInt() : null,
      ),
      _ => VerificationRequiredException(VerificationKind.unknown),
    };
  }
}

// --- Gửi đi ---

Map<String, String> _windowQuery(StayWindow w) => {
  'stayType': w.type.name,
  'startsAt': hotelIso(w.start),
  'endsAt': hotelIso(w.end),
};

String _id(String id) => Uri.encodeComponent(id);

// --- Đọc về ---

/// Phản hồi sai dạng (backend đổi API mà app chưa cập nhật).
const _badResponse = ServerException(
  200,
  'Không đọc được dữ liệu từ máy chủ. Hãy cập nhật app rồi thử lại.',
);

T _parse<T>(T Function() read) {
  try {
    return read();
  } on FormatException {
    throw _badResponse;
  } on TypeError {
    throw _badResponse;
  }
}

List<Object?> _list(Object? body) => body as List<Object?>;

Map<String, Object?> _map(Object? body) => body as Map<String, Object?>;

String _str(Object? map, String key) => _map(map)[key] as String;

int? _int(Object? map, String key) => (_map(map)[key] as num?)?.toInt();

/// Máy chủ cũ không trả các trường này: để trống, không báo lỗi.
HotelPlace _place(Object? address, Object? lat, Object? lng, Object? phone) =>
    HotelPlace(
      address: address is String && address.trim().isNotEmpty ? address : null,
      lat: lat is num ? lat.toDouble() : null,
      lng: lng is num ? lng.toDouble() : null,
      // Chỉ nhận chữ số: chuỗi này đi thẳng vào liên kết gọi điện.
      phone: phone is String && RegExp(r'^[0-9]{8,11}$').hasMatch(phone)
          ? phone
          : null,
    );

DateTime _time(Object? map, String key) => parseHotelTime(_str(map, key));

StayType _stayType(Object? raw) => StayType.values.firstWhere(
  (t) => t.name == raw,
  orElse: () => throw FormatException('stayType $raw'),
);

HotelListing _listing(Object? raw) {
  final h = _map(raw);
  final rules = h['rules'] == null
      ? const <String, Object?>{}
      : _map(h['rules']);
  const fallback = BookingRules();
  return HotelListing(
    hotel: Hotel(
      id: _str(h, 'id'),
      name: _str(h, 'name'),
      areaId: _str(h, 'areaId'),
      areaName: _str(h, 'areaName'),
      place: _place(h['address'], h['lat'], h['lng'], h['phone']),
      stayTypes: {
        for (final t in _list(h['stayTypes']))
          // Loại ở app chưa biết thì bỏ qua, không làm hỏng cả danh sách.
          ...StayType.values.where((s) => s.name == t),
      },
      rules: BookingRules(
        maxHours: _int(rules, 'maxHours') ?? fallback.maxHours,
        bookableDays: _int(rules, 'bookableDays') ?? fallback.bookableDays,
        dayLastStartHour:
            _int(rules, 'dayLastStartHour') ?? fallback.dayLastStartHour,
      ),
    ),
    distanceKm: (h['distanceKm'] as num?)?.toDouble(),
    fromPrice: _int(h, 'fromPriceVnd'),
    roomsLeft: _int(h, 'roomsLeft') ?? 0,
  );
}

RoomOffer _offer(Object? raw) {
  final o = _map(raw);
  return RoomOffer(
    roomType: RoomType(
      id: _str(o, 'roomTypeId'),
      name: _str(o, 'name'),
      imageUrl: o['imageUrl'] is String ? o['imageUrl'] as String : null,
    ),
    description: (o['description'] as String?) ?? '',
    amenities: [
      for (final a in (o['amenities'] as List<Object?>?) ?? const [])
        ...Amenity.values.where((x) => x.name == a),
    ],
    roomsLeft: _int(o, 'roomsLeft') ?? 0,
    price: _int(o, 'priceVnd'),
  );
}

BookingStatus _status(Object? raw) => switch (raw) {
  'confirmed' => BookingStatus.confirmed,
  'cancelled' => BookingStatus.cancelled,
  // "Đơn của tôi" chỉ có đơn đã xác nhận; 'held'/'expired' là API sai.
  _ => throw FormatException('status $raw'),
};

StayStatus _stayStatus(Object? raw) => switch (raw) {
  'reserved' => StayStatus.reserved,
  'checked_in' => StayStatus.checkedIn,
  'checked_out' => StayStatus.checkedOut,
  'cancelled' => StayStatus.cancelled,
  'no_show' => StayStatus.noShow,
  _ => throw FormatException('stayStatus $raw'),
};

Booking _booking(Object? raw) {
  final b = _map(raw);
  return Booking(
    id: _str(b, 'id'),
    code: _str(b, 'code'),
    checkinCode: _str(b, 'checkinCode'),
    hotelName: _str(b, 'hotelName'),
    // Máy chủ cũ không trả, hoặc khách sạn chưa gán khu vực: null, ẩn dòng.
    areaName: b['areaName'] as String?,
    place: _place(
      b['hotelAddress'],
      b['hotelLat'],
      b['hotelLng'],
      b['hotelPhone'],
    ),
    roomType: RoomType(
      id: _str(b, 'roomTypeId'),
      name: _str(b, 'roomTypeName'),
    ),
    window: StayWindow(
      type: _stayType(b['stayType']),
      start: _time(b, 'startsAt'),
      end: _time(b, 'endsAt'),
    ),
    price: _int(b, 'priceVnd'),
    nickname: b['nickname'] as String?,
    status: _status(b['status']),
    stayStatus: _stayStatus(b['stayStatus']),
  );
}
