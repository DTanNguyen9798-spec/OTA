import '../domain/models.dart';
import '../domain/stay_window.dart';

/// Dữ liệu mẫu hoàn toàn: tên khách sạn bịa, giá mẫu, chưa phải quy tắc giá thật.

const sampleAreas = <Area>[
  Area(id: 'q1', name: 'Quận 1'),
  Area(id: 'q3', name: 'Quận 3'),
  Area(id: 'bt', name: 'Bình Thạnh'),
  Area(id: 'pn', name: 'Phú Nhuận'),
  Area(id: 'tb', name: 'Tân Bình'),
];

class TierSpec {
  const TierSpec({
    required this.roomType,
    required this.description,
    required this.amenities,
    required this.rooms,
    required this.hourlyFirst,
    required this.hourlyExtra,
    required this.night,
    required this.day,
  });

  final RoomType roomType;
  final String description;
  final List<Amenity> amenities;
  final int rooms;
  final int hourlyFirst;
  final int hourlyExtra;
  final int night;
  final int day;
}

const tierSpecs = <TierSpec>[
  TierSpec(
    roomType: RoomType(id: 'standard', name: 'Standard'),
    description: 'Phòng gọn, đủ tiện nghi cơ bản.',
    amenities: [Amenity.aircon, Amenity.wifi, Amenity.tv, Amenity.hotWater],
    rooms: 4,
    hourlyFirst: 90000,
    hourlyExtra: 50000,
    night: 300000,
    day: 380000,
  ),
  TierSpec(
    roomType: RoomType(id: 'deluxe', name: 'Deluxe'),
    description: 'Rộng hơn, giường lớn, cách âm tốt.',
    amenities: [
      Amenity.aircon,
      Amenity.wifi,
      Amenity.tv,
      Amenity.hotWater,
      Amenity.fridge,
      Amenity.soundproof,
    ],
    rooms: 3,
    hourlyFirst: 130000,
    hourlyExtra: 70000,
    night: 420000,
    day: 520000,
  ),
  TierSpec(
    roomType: RoomType(id: 'luxury', name: 'Luxury'),
    description: 'Phòng lớn nhất, bồn tắm, yên tĩnh.',
    amenities: [
      Amenity.aircon,
      Amenity.wifi,
      Amenity.tv,
      Amenity.hotWater,
      Amenity.fridge,
      Amenity.soundproof,
      Amenity.bathtub,
      Amenity.parking,
    ],
    rooms: 2,
    hourlyFirst: 190000,
    hourlyExtra: 100000,
    night: 600000,
    day: 720000,
  ),
];

class SampleHotel {
  const SampleHotel({
    required this.hotel,
    required this.distances,
    required this.priceFactor,
  });

  final Hotel hotel;

  /// Khoảng cách (km) tới từng khu vực mẫu, cùng thứ tự [sampleAreas].
  final List<double> distances;
  final double priceFactor;
}

const _all = {StayType.hour, StayType.night, StayType.day};
const _noDay = {StayType.hour, StayType.night};

/// Địa chỉ và số điện thoại (028 0000 00xx) đều là giả.
const sampleHotels = <SampleHotel>[
  SampleHotel(
    hotel: Hotel(
      id: 'h1',
      name: 'Sắc Lam',
      areaId: 'q1',
      areaName: 'Quận 1',
      place: HotelPlace(
        address: '11 Đường Mẫu, Quận 1 (địa chỉ giả)',
        phone: '02800000011',
      ),
      stayTypes: _all,
      rules: BookingRules(maxHours: 12, bookableDays: 7),
    ),
    distances: [0.6, 2.4, 3.1, 3.8, 6.2],
    priceFactor: 1.3,
  ),
  SampleHotel(
    hotel: Hotel(
      id: 'h2',
      name: 'Thanh Vân',
      areaId: 'q1',
      areaName: 'Quận 1',
      place: HotelPlace(
        address: '22 Đường Mẫu, Quận 1 (địa chỉ giả)',
        phone: '02800000022',
      ),
      stayTypes: _noDay,
    ),
    distances: [1.4, 1.9, 4.0, 3.2, 5.5],
    priceFactor: 1.1,
  ),
  SampleHotel(
    hotel: Hotel(
      id: 'h3',
      name: 'Nguyệt Quế',
      areaId: 'q3',
      areaName: 'Quận 3',
      place: HotelPlace(
        address: '33 Đường Mẫu, Quận 3 (địa chỉ giả)',
        phone: '02800000033',
      ),
      stayTypes: _all,
      // Theo ngày chỉ nhận khách vào tới 22:00.
      rules: BookingRules(dayLastStartHour: 22),
    ),
    distances: [2.2, 0.5, 3.6, 1.8, 4.1],
    priceFactor: 1.0,
  ),
  SampleHotel(
    hotel: Hotel(
      id: 'h4',
      name: 'Bạch Dương',
      areaId: 'bt',
      areaName: 'Bình Thạnh',
      place: HotelPlace(
        address: '44 Đường Mẫu, Bình Thạnh (địa chỉ giả)',
        phone: '02800000044',
      ),
      stayTypes: _all,
    ),
    distances: [3.4, 3.9, 0.8, 2.6, 6.8],
    priceFactor: 0.9,
  ),
  SampleHotel(
    hotel: Hotel(
      id: 'h5',
      name: 'Hải Đường',
      areaId: 'pn',
      areaName: 'Phú Nhuận',
      place: HotelPlace(
        address: '55 Đường Mẫu, Phú Nhuận (địa chỉ giả)',
        phone: '02800000055',
      ),
      stayTypes: _noDay,
    ),
    distances: [3.7, 2.0, 2.9, 0.4, 3.3],
    priceFactor: 1.0,
  ),
  SampleHotel(
    hotel: Hotel(
      id: 'h6',
      name: 'An Nhiên',
      areaId: 'pn',
      areaName: 'Phú Nhuận',
      place: HotelPlace(
        address: '66 Đường Mẫu, Phú Nhuận (địa chỉ giả)',
        phone: '02800000066',
      ),
      stayTypes: _all,
    ),
    distances: [4.1, 2.6, 3.4, 1.1, 2.8],
    priceFactor: 1.2,
  ),
  SampleHotel(
    hotel: Hotel(
      id: 'h7',
      name: 'Trúc Lâm',
      areaId: 'tb',
      areaName: 'Tân Bình',
      place: HotelPlace(
        address: '77 Đường Mẫu, Tân Bình (địa chỉ giả)',
        phone: '02800000077',
      ),
      stayTypes: _all,
    ),
    distances: [6.0, 4.5, 6.5, 3.0, 0.7],
    priceFactor: 0.9,
  ),
  SampleHotel(
    hotel: Hotel(
      id: 'h8',
      name: 'Vọng Nguyệt',
      areaId: 'tb',
      areaName: 'Tân Bình',
      place: HotelPlace(
        address: '88 Đường Mẫu, Tân Bình (địa chỉ giả)',
        phone: '02800000088',
      ),
      stayTypes: _noDay,
    ),
    distances: [6.4, 4.9, 7.0, 3.6, 1.5],
    priceFactor: 0.8,
  ),
];
