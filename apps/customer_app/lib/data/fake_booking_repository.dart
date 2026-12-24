import 'dart:async';
import 'dart:math';

import '../core/clock.dart';
import '../domain/exceptions.dart';
import '../domain/models.dart';
import '../domain/nickname.dart';
import '../domain/stay_window.dart';
import 'booking_repository.dart';
import 'sample_data.dart';

/// Bản giả chạy trong bộ nhớ. Không gọi mạng, mất dữ liệu khi tắt app.
class FakeBookingRepository implements BookingRepository {
  FakeBookingRepository({
    required this.clock,
    Random? random,
    this.varyAvailability = true,
    bool seedDemoBookings = true,
    this.latency = Duration.zero,
  }) : _random = random ?? Random() {
    if (seedDemoBookings) _seed();
  }

  final Clock clock;
  final Random _random;

  /// Bật: số phòng còn đổi theo khung giờ cho giống thật. Tắt: luôn đủ phòng (dùng khi test).
  final bool varyAvailability;
  final Duration latency;

  final Map<String, Hold> _holds = {};
  final List<Booking> _bookings = [];

  /// Giữ chỗ đã thành đơn: mã giữ chỗ -> mã đơn.
  final Map<String, String> _confirmed = {};
  final _changes = StreamController<void>.broadcast();
  int _seq = 0;

  static const _codeAlphabet = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';

  Future<void> _wait() async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
  }

  SampleHotel _sample(String hotelId) =>
      sampleHotels.firstWhere((s) => s.hotel.id == hotelId);

  TierSpec _spec(RoomType type) =>
      tierSpecs.firstWhere((s) => s.roomType == type);

  int _price(SampleHotel s, TierSpec spec, StayWindow w) {
    final raw = switch (w.type) {
      StayType.hour => spec.hourlyFirst + spec.hourlyExtra * (w.hours - 1),
      StayType.night => spec.night,
      StayType.day => spec.day,
    };
    return (raw * s.priceFactor / 1000).round() * 1000;
  }

  int _roomsLeft(SampleHotel s, TierSpec spec, StayWindow w) {
    var n = spec.rooms;
    if (varyAvailability) {
      final slot = w.start.millisecondsSinceEpoch ~/ (stepMinutes * 60000);
      final h =
          (slot * 31 +
                  sampleHotels.indexOf(s) * 17 +
                  tierSpecs.indexOf(spec) * 7)
              .abs();
      n -= ((h * 7919) ~/ 3) % 4;
    }
    final now = clock();
    for (final hold in _holds.values) {
      if (hold.isExpired(now)) continue;
      if (_sameRoom(hold.hotelName, hold.roomType, s, spec) &&
          hold.window.overlaps(w)) {
        n--;
      }
    }
    for (final b in _bookings) {
      if (b.status != BookingStatus.confirmed) continue;
      if (_sameRoom(b.hotelName, b.roomType, s, spec) && b.window.overlaps(w)) {
        n--;
      }
    }
    return max(0, n);
  }

  bool _sameRoom(
    String hotelName,
    RoomType type,
    SampleHotel s,
    TierSpec spec,
  ) => hotelName == s.hotel.name && type == spec.roomType;

  List<RoomOffer> _offers(SampleHotel s, StayWindow w) => [
    for (final spec in tierSpecs)
      RoomOffer(
        roomType: spec.roomType,
        description: spec.description,
        amenities: spec.amenities,
        roomsLeft: _roomsLeft(s, spec, w),
        price: _price(s, spec, w),
      ),
  ];

  @override
  Future<List<Area>> areas() async {
    await _wait();
    return sampleAreas;
  }

  @override
  Future<BookingRules> searchRules() async {
    await _wait();
    return BookingRules.widest(sampleHotels.map((s) => s.hotel.rules));
  }

  @override
  Future<List<HotelListing>> searchHotels({
    required String areaId,
    required StayWindow window,
  }) async {
    await _wait();
    final areaIndex = sampleAreas.indexWhere((a) => a.id == areaId);
    if (areaIndex < 0) return const [];
    final listings = <HotelListing>[];
    for (final s in sampleHotels) {
      if (!s.hotel.stayTypes.contains(window.type)) continue;
      // Giờ vào vừa trôi qua thì vẫn hiện, lúc giữ chỗ mới từ chối.
      final at = clock();
      if (!isBookableWindow(
        window,
        window.start.isBefore(at) ? window.start : at,
        rules: s.hotel.rules,
      )) {
        continue;
      }
      final offers = _offers(s, window);
      final open = offers.where((o) => o.roomsLeft > 0).toList();
      listings.add(
        HotelListing(
          hotel: s.hotel,
          distanceKm: s.distances[areaIndex],
          fromPrice: open.isEmpty
              ? null
              : open.map((o) => o.price!).reduce(min),
          roomsLeft: open.fold(0, (sum, o) => sum + o.roomsLeft),
        ),
      );
    }
    listings.sort((a, b) {
      final soldA = a.roomsLeft == 0 ? 1 : 0;
      final soldB = b.roomsLeft == 0 ? 1 : 0;
      if (soldA != soldB) return soldA - soldB;
      return (a.distanceKm ?? 0).compareTo(b.distanceKm ?? 0);
    });
    return listings;
  }

  @override
  Future<List<RoomOffer>> offers({
    required String hotelId,
    required StayWindow window,
  }) async {
    await _wait();
    return _offers(_sample(hotelId), window);
  }

  @override
  Future<Hold> createHold({
    required Hotel hotel,
    required RoomType roomType,
    required StayWindow window,
  }) async {
    await _wait();
    // Từ đây không có await: kiểm tra còn phòng và ghi giữ chỗ là một bước
    // liền, tương ứng một transaction ở backend thật.
    final now = clock();
    final s = _sample(hotel.id);
    if (!s.hotel.stayTypes.contains(window.type) ||
        !isBookableWindow(window, now, rules: s.hotel.rules)) {
      throw const InvalidWindowException();
    }
    final spec = _spec(roomType);
    if (_roomsLeft(s, spec, window) <= 0) throw const SoldOutException();
    final hold = Hold(
      id: 'hold-${++_seq}',
      hotelName: s.hotel.name,
      areaName: s.hotel.areaName,
      place: s.hotel.place,
      roomType: roomType,
      window: window,
      price: _price(s, spec, window),
      createdAt: now,
      expiresAt: now.add(holdDuration),
    );
    _holds[hold.id] = hold;
    return hold;
  }

  @override
  Future<void> releaseHold(String holdId) async {
    _holds.remove(holdId);
  }

  @override
  Future<Booking> confirmHold({
    required String holdId,
    required String nickname,
  }) async {
    await _wait();
    // Gọi lại sau khi đã thành đơn: trả đơn cũ, như backend.
    final done = _confirmed[holdId];
    if (done != null) {
      return _bookings.firstWhere((b) => b.id == done);
    }
    final hold = _holds[holdId];
    if (hold == null) throw const HoldExpiredException();
    if (hold.isExpired(clock())) {
      _holds.remove(holdId);
      throw const HoldExpiredException();
    }
    final error = validateNickname(nickname);
    if (error != null) throw InvalidNicknameException(error);
    _holds.remove(holdId);
    final booking = Booking(
      id: 'booking-${++_seq}',
      code: _newCode(),
      checkinCode: _newCheckinCode(),
      hotelName: hold.hotelName,
      areaName: hold.areaName,
      place: hold.place,
      roomType: hold.roomType,
      window: hold.window,
      price: hold.price,
      nickname: nickname.trim(),
      status: BookingStatus.confirmed,
    );
    _bookings.add(booking);
    _confirmed[holdId] = booking.id;
    _changes.add(null);
    return booking;
  }

  @override
  Future<List<Booking>> bookings() async {
    await _wait();
    return List.unmodifiable(_bookings);
  }

  @override
  Future<Booking> cancelBooking(String bookingId) async {
    await _wait();
    final i = _bookings.indexWhere((b) => b.id == bookingId);
    if (i < 0) throw const BookingNotFoundException();
    final b = _bookings[i];
    // Như backend: huỷ đơn đã huỷ trả về đơn (200), không báo lỗi.
    if (b.isCancelled) return b;
    if (!b.canCancel(clock())) throw const BookingNotCancellableException();
    final cancelled = b.copyWith(status: BookingStatus.cancelled);
    _bookings[i] = cancelled;
    _changes.add(null);
    return cancelled;
  }

  @override
  Stream<void> get changes => _changes.stream;

  @override
  bool get isSample => true;

  String _newCode() {
    String code;
    do {
      final tail = List.generate(
        6,
        (_) => _codeAlphabet[_random.nextInt(_codeAlphabet.length)],
      ).join();
      code = tail;
    } while (_bookings.any((b) => b.code == code));
    return code;
  }

  String _newCheckinCode() {
    String code;
    do {
      code = (100000 + _random.nextInt(900000)).toString();
    } while (_bookings.any((b) => b.checkinCode == code));
    return code;
  }

  /// Hai đơn cũ (đã xong, đã huỷ) để màn "Đơn của tôi" có nội dung ngay.
  void _seed() {
    final today = dateOnly(clock());
    final past = hourlyWindow(
      date: DateTime.utc(today.year, today.month, today.day - 2),
      startMinute: 20 * 60,
      hours: 2,
    );
    final cancelledWindow = nightWindow(
      DateTime.utc(today.year, today.month, today.day + 1),
    );
    final s = sampleHotels[2];
    _bookings.addAll([
      Booking(
        id: 'booking-seed-1',
        code: _newCode(),
        checkinCode: _newCheckinCode(),
        hotelName: s.hotel.name,
        areaName: s.hotel.areaName,
        place: s.hotel.place,
        roomType: tierSpecs[0].roomType,
        window: past,
        price: _price(s, tierSpecs[0], past),
        nickname: 'Mây Trắng',
        status: BookingStatus.confirmed,
      ),
      Booking(
        id: 'booking-seed-2',
        code: _newCode(),
        checkinCode: _newCheckinCode(),
        hotelName: sampleHotels[3].hotel.name,
        areaName: sampleHotels[3].hotel.areaName,
        place: sampleHotels[3].hotel.place,
        roomType: tierSpecs[1].roomType,
        window: cancelledWindow,
        price: _price(sampleHotels[3], tierSpecs[1], cancelledWindow),
        nickname: 'Mây Trắng',
        status: BookingStatus.cancelled,
      ),
    ]);
  }
}
