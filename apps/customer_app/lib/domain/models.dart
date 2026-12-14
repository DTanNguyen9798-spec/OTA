import 'stay_window.dart';

enum Amenity {
  aircon,
  wifi,
  tv,
  hotWater,
  fridge,
  soundproof,
  bathtub,
  parking,
}

enum RoomTier {
  standard('Standard'),
  deluxe('Deluxe'),
  luxury('Luxury');

  const RoomTier(this.label);

  final String label;
}

class Area {
  const Area({required this.id, required this.name});

  final String id;
  final String name;
}

class Hotel {
  const Hotel({
    required this.id,
    required this.name,
    required this.areaId,
    required this.areaName,
    required this.stayTypes,
    this.rules = const BookingRules(),
  });

  final String id;
  final String name;
  final String areaId;
  final String areaName;

  /// Các loại ở khách sạn này nhận.
  final Set<StayType> stayTypes;
  final BookingRules rules;
}

/// Một dòng trong danh sách tìm kiếm, tính cho một khung giờ cụ thể.
class HotelListing {
  const HotelListing({
    required this.hotel,
    required this.distanceKm,
    required this.fromPrice,
    required this.roomsLeft,
  });

  final Hotel hotel;
  final double distanceKm;

  /// Giá mẫu thấp nhất trong các hạng còn phòng; null nếu hết phòng.
  final int? fromPrice;
  final int roomsLeft;
}

/// Một hạng phòng của khách sạn, tính cho một khung giờ cụ thể.
class RoomOffer {
  const RoomOffer({
    required this.tier,
    required this.description,
    required this.amenities,
    required this.roomsLeft,
    required this.price,
  });

  final RoomTier tier;
  final String description;
  final List<Amenity> amenities;
  final int roomsLeft;

  /// Giá mẫu của cả khung giờ, đồng.
  final int price;
}

class Hold {
  const Hold({
    required this.id,
    required this.hotelName,
    required this.areaName,
    required this.tier,
    required this.window,
    required this.price,
    required this.createdAt,
    required this.expiresAt,
  });

  final String id;
  final String hotelName;
  final String areaName;
  final RoomTier tier;
  final StayWindow window;
  final int price;
  final DateTime createdAt;

  /// Thời điểm hết hạn. Đếm ngược luôn tính từ mốc này.
  final DateTime expiresAt;

  Duration remaining(DateTime now) {
    final r = expiresAt.difference(now);
    return r.isNegative ? Duration.zero : r;
  }

  bool isExpired(DateTime now) => !now.isBefore(expiresAt);
}

enum BookingStatus { confirmed, cancelled }

enum BookingBucket {
  upcoming('Sắp tới'),
  done('Đã xong'),
  cancelled('Đã huỷ');

  const BookingBucket(this.label);

  final String label;
}

class Booking {
  const Booking({
    required this.id,
    required this.code,
    required this.checkinCode,
    required this.hotelName,
    required this.areaName,
    required this.tier,
    required this.window,
    required this.price,
    required this.nickname,
    required this.status,
  });

  final String id;

  /// Mã đơn, ví dụ DH-7K4M2P.
  final String code;

  /// Mã check-in 6 chữ số, đưa cho lễ tân.
  final String checkinCode;
  final String hotelName;
  final String areaName;
  final RoomTier tier;
  final StayWindow window;
  final int price;
  final String nickname;
  final BookingStatus status;

  BookingBucket bucket(DateTime now) {
    if (status == BookingStatus.cancelled) return BookingBucket.cancelled;
    return window.end.isAfter(now)
        ? BookingBucket.upcoming
        : BookingBucket.done;
  }

  /// Đơn đang ở (đã qua giờ vào, chưa tới giờ ra).
  bool isInProgress(DateTime now) =>
      status == BookingStatus.confirmed &&
      !window.start.isAfter(now) &&
      window.end.isAfter(now);

  /// Chỉ huỷ được khi chưa tới giờ vào.
  bool canCancel(DateTime now) =>
      status == BookingStatus.confirmed && window.start.isAfter(now);

  Booking copyWith({BookingStatus? status}) => Booking(
    id: id,
    code: code,
    checkinCode: checkinCode,
    hotelName: hotelName,
    areaName: areaName,
    tier: tier,
    window: window,
    price: price,
    nickname: nickname,
    status: status ?? this.status,
  );
}
