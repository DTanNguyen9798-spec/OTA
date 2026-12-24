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

/// Hạng phòng do từng khách sạn tự đặt (bảng `room_types` ở backend).
class RoomType {
  const RoomType({required this.id, required this.name, this.imageUrl});

  final String id;
  final String name;

  /// null: chưa có ảnh.
  final String? imageUrl;

  @override
  bool operator ==(Object other) => other is RoomType && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class Area {
  const Area({required this.id, required this.name});

  final String id;
  final String name;
}

/// Địa chỉ, toạ độ và số điện thoại khách sạn để khách tìm đường, gọi. Thiếu gì thì null.
class HotelPlace {
  const HotelPlace({this.address, this.lat, this.lng, this.phone});

  final String? address;
  final double? lat;
  final double? lng;

  /// Số công khai của khách sạn, chỉ gồm chữ số.
  final String? phone;

  String? get coordinates => lat == null || lng == null ? null : '$lat,$lng';

  /// Trang chỉ đường của Google Maps: máy mở bằng ứng dụng bản đồ nếu có. Ưu tiên toạ độ,
  /// không có thì theo địa chỉ; không có cả hai thì null. Không gửi vị trí của khách.
  Uri? get directionsUrl {
    final destination = coordinates ?? address;
    if (destination == null) return null;
    return Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': destination,
    });
  }
}

class Hotel {
  const Hotel({
    required this.id,
    required this.name,
    required this.areaId,
    required this.areaName,
    required this.stayTypes,
    this.rules = const BookingRules(),
    this.place = const HotelPlace(),
  });

  final String id;
  final String name;
  final String areaId;
  final String areaName;

  /// Các loại ở khách sạn này nhận.
  final Set<StayType> stayTypes;
  final BookingRules rules;
  final HotelPlace place;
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

  /// null: chưa có toạ độ khách sạn, không hiện khoảng cách.
  final double? distanceKm;

  /// Giá thấp nhất trong các hạng còn phòng; null nếu hết phòng hoặc chưa có giá.
  final int? fromPrice;
  final int roomsLeft;
}

/// Một hạng phòng của khách sạn, tính cho một khung giờ cụ thể.
class RoomOffer {
  const RoomOffer({
    required this.roomType,
    required this.description,
    required this.amenities,
    required this.roomsLeft,
    required this.price,
  });

  final RoomType roomType;

  /// Có thể rỗng.
  final String description;
  final List<Amenity> amenities;
  final int roomsLeft;

  /// Giá của cả khung giờ, đồng. null: khách sạn chưa có bảng giá.
  final int? price;
}

class Hold {
  const Hold({
    required this.id,
    required this.hotelName,
    required this.areaName,
    required this.roomType,
    required this.window,
    required this.price,
    required this.createdAt,
    required this.expiresAt,
    this.place = const HotelPlace(),
  });

  final String id;
  final String hotelName;
  final String areaName;
  final RoomType roomType;
  final StayWindow window;
  final int? price;
  final DateTime createdAt;

  /// Thời điểm hết hạn theo đồng hồ của máy này (bản nối API đã bù độ lệch
  /// với giờ máy chủ). Đếm ngược luôn tính từ mốc này.
  final DateTime expiresAt;
  final HotelPlace place;

  Duration remaining(DateTime now) {
    final r = expiresAt.difference(now);
    return r.isNegative ? Duration.zero : r;
  }

  bool isExpired(DateTime now) => !now.isBefore(expiresAt);
}

/// Trạng thái đơn. "Đơn của tôi" chỉ có đơn đã xác nhận, nên không có `held`
/// hay `expired`.
enum BookingStatus { confirmed, cancelled }

/// Lượt ở của đơn, do quầy cập nhật.
enum StayStatus {
  reserved('Sắp tới'),
  checkedIn('Đang ở'),
  checkedOut('Đã trả phòng'),
  cancelled('Đã huỷ'),
  noShow('Không đến');

  const StayStatus(this.label);

  final String label;
}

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
    this.areaName,
    this.place = const HotelPlace(),
    required this.roomType,
    required this.window,
    required this.price,
    required this.nickname,
    required this.status,
    this.stayStatus = StayStatus.reserved,
  });

  final String id;

  /// Mã đơn 6 ký tự, ví dụ 7K4M2P.
  final String code;

  /// Mã check-in 6 chữ số, đưa cho lễ tân.
  final String checkinCode;
  final String hotelName;

  /// null: máy chủ không trả khu vực trong đơn.
  final String? areaName;
  final HotelPlace place;
  final RoomType roomType;
  final StayWindow window;
  final int? price;

  /// Biệt danh lúc xác nhận; máy chủ có thể trả null.
  final String? nickname;
  final BookingStatus status;
  final StayStatus stayStatus;

  bool get isCancelled =>
      status == BookingStatus.cancelled || stayStatus == StayStatus.cancelled;

  BookingBucket bucket(DateTime now) {
    if (isCancelled) return BookingBucket.cancelled;
    return switch (stayStatus) {
      StayStatus.checkedOut || StayStatus.noShow => BookingBucket.done,
      StayStatus.checkedIn => BookingBucket.upcoming,
      _ =>
        window.end.isAfter(now) ? BookingBucket.upcoming : BookingBucket.done,
    };
  }

  /// Đang ở: quầy đã nhận khách, chưa trả phòng.
  bool isInProgress(DateTime now) =>
      !isCancelled && stayStatus == StayStatus.checkedIn;

  /// Như backend: huỷ được khi chưa nhận phòng và chưa qua giờ ra.
  bool canCancel(DateTime now) =>
      !isCancelled &&
      stayStatus == StayStatus.reserved &&
      window.end.isAfter(now);

  /// Nhãn trạng thái ngắn cho danh sách và chi tiết.
  String label(DateTime now) => switch (stayStatus) {
    _ when isCancelled => BookingBucket.cancelled.label,
    StayStatus.checkedIn ||
    StayStatus.checkedOut ||
    StayStatus.noShow => stayStatus.label,
    _ => bucket(now).label,
  };

  Booking copyWith({BookingStatus? status, StayStatus? stayStatus}) => Booking(
    id: id,
    code: code,
    checkinCode: checkinCode,
    hotelName: hotelName,
    areaName: areaName,
    place: place,
    roomType: roomType,
    window: window,
    price: price,
    nickname: nickname,
    status: status ?? this.status,
    stayStatus: stayStatus ?? this.stayStatus,
  );
}
