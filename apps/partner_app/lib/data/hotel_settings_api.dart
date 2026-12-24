import 'api_client.dart';

/// Quy tắc nhận khách đặt trên app (backend `hotel/booking-rules`).
class BookingRules {
  const BookingRules({
    required this.maxHours,
    required this.bookableDays,
    required this.dayLastStartHour,
  });

  factory BookingRules.fromJson(Map<String, Object?> json) => BookingRules(
    maxHours: json['maxHours'] as int,
    bookableDays: json['bookableDays'] as int,
    dayLastStartHour: json['dayLastStartHour'] as int,
  );

  /// "Theo giờ": số giờ tối đa một lượt.
  final int maxHours;

  /// Số ngày đặt trước được, tính cả hôm nay.
  final int bookableDays;

  /// "Theo ngày": giờ vào trễ nhất, đếm từ 00:00 ngày đặt. 27 là 03:00 hôm sau.
  final int dayLastStartHour;
}

/// Khoảng hợp lệ, giống `BOOKING_RULE_LIMITS` của backend.
const bookingRuleLimits = (
  maxHours: (min: 1, max: 24),
  bookableDays: (min: 1, max: 30),
  dayLastStartHour: (min: 14, max: 35),
);

/// Khoảng phút dọn phòng hợp lệ, giống `CLEANING_MINUTES_LIMITS` của backend.
const cleaningMinuteLimits = (min: 0, max: 1440);

/// Số nhận tin dự phòng. Máy chủ chỉ trả 3 số cuối, app không bao giờ có số đầy đủ.
class AlertContact {
  const AlertContact({
    required this.id,
    required this.label,
    required this.last3,
  });

  factory AlertContact.fromJson(Map<String, Object?> json) => AlertContact(
    id: json['id'] as String,
    label: json['label'] as String,
    last3: json['last3'] as String,
  );

  final String id;
  final String label;
  final String last3;
}

class AlertContactList {
  const AlertContactList({
    required this.contacts,
    required this.maxContacts,
    required this.encryptionAvailable,
  });

  factory AlertContactList.fromJson(Map<String, Object?> json) =>
      AlertContactList(
        contacts: (json['contacts'] as List<Object?>)
            .cast<Map<String, Object?>>()
            .map(AlertContact.fromJson)
            .toList(),
        maxContacts: json['maxContacts'] as int,
        encryptionAvailable: json['encryptionAvailable'] as bool,
      );

  final List<AlertContact> contacts;
  final int maxContacts;

  /// false: máy chủ chưa có khoá mã hoá, chưa thêm số được.
  final bool encryptionAvailable;
}

/// Báo lại bằng tin nhắn khi đơn chưa ai nhận sau 60 giây (backend `hotel/alert-settings`).
class AlertSettings {
  const AlertSettings({
    required this.enabled,
    required this.dailyLimit,
    required this.defaultDailyLimit,
    required this.effectiveDailyLimit,
    required this.usedToday,
    required this.limitReached,
    required this.providerConfigured,
  });

  factory AlertSettings.fromJson(Map<String, Object?> json) => AlertSettings(
    enabled: json['enabled'] as bool,
    dailyLimit: json['dailyLimit'] as int?,
    defaultDailyLimit: json['defaultDailyLimit'] as int,
    effectiveDailyLimit: json['effectiveDailyLimit'] as int,
    usedToday: json['usedToday'] as int,
    limitReached: json['limitReached'] as bool,
    providerConfigured: json['providerConfigured'] as bool,
  );

  final bool enabled;

  /// Hạn mức riêng của khách sạn; `null` là theo máy chủ ([defaultDailyLimit]).
  final int? dailyLimit;
  final int defaultDailyLimit;
  final int effectiveDailyLimit;

  /// Tin đã tính vào hạn mức hôm nay, theo múi giờ khách sạn.
  final int usedToday;

  /// Đang bật mà hết hạn mức hôm nay: tin nhắn dự phòng đang tắt, chuông vẫn reo.
  final bool limitReached;

  /// false: máy chủ chưa nối nhà cung cấp tin nhắn, bật lên cũng chưa gửi.
  final bool providerConfigured;
}

/// Khoảng hạn mức tin mỗi ngày, giống `DAILY_LIMIT_BOUNDS` của backend.
const alertDailyLimitBounds = (min: 0, max: 1000);

/// Số đo nhận đơn trong một ngày (backend `hotel/ack-stats`), ngày theo múi giờ khách sạn.
class AckStatsDay {
  const AckStatsDay({
    required this.day,
    required this.orders,
    required this.acknowledgedInTime,
    required this.acknowledgedLate,
    required this.notAcknowledged,
    required this.messages,
  });

  factory AckStatsDay.fromJson(Map<String, Object?> json) => AckStatsDay(
    day: json['day'] as String? ?? '',
    orders: json['orders'] as int,
    acknowledgedInTime: json['acknowledgedInTime'] as int,
    acknowledgedLate: json['acknowledgedLate'] as int,
    notAcknowledged: json['notAcknowledged'] as int,
    messages: json['messages'] as int,
  );

  /// `YYYY-MM-DD`; rỗng ở dòng tổng.
  final String day;

  /// Đơn cần nhận đã có kết quả (đã nhận, hoặc đã quá 60 giây).
  final int orders;
  final int acknowledgedInTime;
  final int acknowledgedLate;

  /// Quá 60 giây chưa ai nhận. Đơn huỷ/hết hạn không tính.
  final int notAcknowledged;

  /// Tin nhắn dự phòng đã tính vào hạn mức (tốn tiền).
  final int messages;

  /// Phần trăm nhận trong 60 giây, làm tròn; `null` khi chưa có đơn.
  int? get inTimePercent =>
      orders == 0 ? null : (acknowledgedInTime * 100 / orders).round();
}

class AckStats {
  const AckStats({required this.daily, required this.totals});

  factory AckStats.fromJson(Map<String, Object?> json) => AckStats(
    daily: (json['daily'] as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(AckStatsDay.fromJson)
        .toList(),
    totals: AckStatsDay.fromJson(json['totals'] as Map<String, Object?>),
  );

  /// Từ cũ tới mới, ngày cuối là hôm nay.
  final List<AckStatsDay> daily;
  final AckStatsDay totals;
}

/// Một đơn nhận sau 60 giây. Giờ là chuỗi `YYYY-MM-DD HH:MM:SS` theo giờ khách sạn.
class LateAckOrder {
  const LateAckOrder({
    required this.bookingCode,
    required this.waitingSince,
    required this.acknowledgedAt,
    required this.waitedSeconds,
  });

  factory LateAckOrder.fromJson(Map<String, Object?> json) => LateAckOrder(
    bookingCode: json['bookingCode'] as String,
    waitingSince: json['waitingSince'] as String,
    acknowledgedAt: json['acknowledgedAt'] as String,
    waitedSeconds: json['waitedSeconds'] as int,
  );

  final String bookingCode;
  final String waitingSince;
  final String acknowledgedAt;
  final int waitedSeconds;
}

/// Đơn nhận trễ của một nhân viên trong tháng (backend `hotel/ack-stats/late`).
class LateAckStaff {
  const LateAckStaff({
    required this.staffCode,
    required this.acknowledged,
    required this.late,
    required this.lateOrders,
  });

  factory LateAckStaff.fromJson(Map<String, Object?> json) => LateAckStaff(
    staffCode: json['staffCode'] as String,
    acknowledged: json['acknowledged'] as int,
    late: json['late'] as int,
    lateOrders: (json['lateOrders'] as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(LateAckOrder.fromJson)
        .toList(),
  );

  final String staffCode;

  /// Mọi đơn người này đã nhận trong tháng, kể cả nhận kịp.
  final int acknowledged;
  final int late;

  /// Mới nhất trước.
  final List<LateAckOrder> lateOrders;
}

/// Ẩn danh thông tin khách (backend `hotel/guest-privacy`). Hai nút độc lập: của khách
/// sạn ([anonymous], chủ/quản lý đổi ở đây) và của quản trị app Khách
/// ([guestAppAnonymous], chỉ xem). Đơn đặt qua app Khách chỉ hiện đủ khi cả hai đều tắt.
class GuestPrivacy {
  const GuestPrivacy({
    required this.anonymous,
    required this.guestAppAnonymous,
  });

  factory GuestPrivacy.fromJson(Map<String, Object?> json) => GuestPrivacy(
    anonymous: json['anonymous'] as bool,
    guestAppAnonymous: json['guestAppAnonymous'] as bool,
  );

  final bool anonymous;
  final bool guestAppAnonymous;
}

/// Khu vực dùng chung cả hệ thống (backend `areas`). Chỉ quản trị hệ thống tạo, sửa.
class Area {
  const Area({required this.id, required this.name});

  factory Area.fromJson(Map<String, Object?> json) =>
      Area(id: json['id'] as String, name: json['name'] as String);

  final String id;
  final String name;
}

/// Khu vực của khách sạn (backend `hotel/area`). Chưa gán thì cả hai `null`.
class HotelArea {
  const HotelArea({required this.areaId, required this.areaName});

  factory HotelArea.fromJson(Map<String, Object?> json) => HotelArea(
    areaId: json['areaId'] as String?,
    areaName: json['areaName'] as String?,
  );

  final String? areaId;
  final String? areaName;
}

/// Kênh và việc được đánh dấu đơn không hoàn tiền (backend
/// `hotel/non-refundable-channels`). Không có kênh app Khách và tại quầy.
class NonRefundableChannel {
  const NonRefundableChannel({
    required this.code,
    required this.name,
    required this.isActive,
    required this.enabled,
  });

  factory NonRefundableChannel.fromJson(Map<String, Object?> json) =>
      NonRefundableChannel(
        code: json['code'] as String,
        name: json['name'] as String,
        isActive: json['isActive'] as bool,
        enabled: json['enabled'] as bool,
      );

  final String code;
  final String name;

  /// false: kênh đã ngừng nhận đơn mới, đơn cũ vẫn đánh dấu được.
  final bool isActive;
  final bool enabled;
}

/// Cài đặt khách sạn. Lỗi ném [ApiException]. Không ghi log: body có số điện thoại.
abstract interface class HotelSettingsApi {
  Future<BookingRules> bookingRules();

  /// Chỉ gửi trường truyền vào (cần ít nhất một), để không đè phần người khác vừa sửa.
  Future<BookingRules> updateBookingRules({
    int? maxHours,
    int? bookableDays,
    int? dayLastStartHour,
  });

  /// Phút dọn phòng giữa hai khách (backend `hotel/cleaning`).
  Future<int> cleaningMinutes();
  Future<int> updateCleaningMinutes(int minutes);

  /// Nút ẩn danh thông tin khách của khách sạn.
  Future<GuestPrivacy> guestPrivacy();
  Future<GuestPrivacy> updateGuestPrivacy({required bool anonymous});
  Future<AlertContactList> alertContacts();

  /// Bật báo lại và hạn mức tin mỗi ngày. Chủ và quản lý sửa được.
  Future<AlertSettings> alertSettings();
  Future<AlertSettings> updateAlertEnabled({required bool enabled});

  /// [dailyLimit] `null`: về theo máy chủ.
  Future<AlertSettings> updateAlertDailyLimit(int? dailyLimit);

  /// Tỷ lệ đơn nhận trong 60 giây và số tin nhắn mỗi ngày, [days] ngày gần nhất tính cả
  /// hôm nay (1 đến 30). Chỉ chủ và quản lý.
  Future<AckStats> ackStats({int days = 7});

  /// [month] dạng `YYYY-MM`. Chỉ chủ, quản lý.
  Future<List<LateAckStaff>> lateAcks(String month);

  /// [phone] gửi thẳng lên máy chủ, không giữ lại ở app.
  Future<void> addAlertContact({required String label, required String phone});
  Future<void> removeAlertContact(String id);

  /// Danh sách khu vực để chọn, đã xếp theo thứ tự của máy chủ. Chỉ chủ.
  Future<List<Area>> areas();
  Future<HotelArea> hotelArea();
  Future<HotelArea> assignHotelArea(String areaId);
  Future<HotelArea> unassignHotelArea();

  /// Kênh được đánh dấu đơn không hoàn tiền. Chỉ chủ.
  Future<List<NonRefundableChannel>> nonRefundableChannels();
  Future<NonRefundableChannel> updateNonRefundableChannel(
    String code, {
    required bool enabled,
  });
}

class HttpHotelSettingsApi implements HotelSettingsApi {
  HttpHotelSettingsApi(this.client);

  final ApiClient client;

  @override
  Future<BookingRules> bookingRules() async => BookingRules.fromJson(
    await client.get('hotel/booking-rules') as Map<String, Object?>,
  );

  @override
  Future<BookingRules> updateBookingRules({
    int? maxHours,
    int? bookableDays,
    int? dayLastStartHour,
  }) async => BookingRules.fromJson(
    await client.patch('hotel/booking-rules', {
      'maxHours': ?maxHours,
      'bookableDays': ?bookableDays,
      'dayLastStartHour': ?dayLastStartHour,
    }) as Map<String, Object?>,
  );

  @override
  Future<int> cleaningMinutes() async =>
      (await client.get('hotel/cleaning')
              as Map<String, Object?>)['cleaningMinutes']
          as int;

  @override
  Future<int> updateCleaningMinutes(int minutes) async =>
      (await client.patch('hotel/cleaning', {'cleaningMinutes': minutes})
              as Map<String, Object?>)['cleaningMinutes']
          as int;

  @override
  Future<GuestPrivacy> guestPrivacy() async => GuestPrivacy.fromJson(
    await client.get('hotel/guest-privacy') as Map<String, Object?>,
  );

  @override
  Future<GuestPrivacy> updateGuestPrivacy({required bool anonymous}) async =>
      GuestPrivacy.fromJson(
        await client.patch('hotel/guest-privacy', {'anonymous': anonymous})
            as Map<String, Object?>,
      );

  @override
  Future<AlertContactList> alertContacts() async => AlertContactList.fromJson(
    await client.get('alert-contacts') as Map<String, Object?>,
  );

  @override
  Future<AlertSettings> alertSettings() async => AlertSettings.fromJson(
    await client.get('hotel/alert-settings') as Map<String, Object?>,
  );

  @override
  Future<AlertSettings> updateAlertEnabled({required bool enabled}) async =>
      AlertSettings.fromJson(
        await client.patch('hotel/alert-settings', {'enabled': enabled})
            as Map<String, Object?>,
      );

  @override
  Future<AlertSettings> updateAlertDailyLimit(int? dailyLimit) async =>
      AlertSettings.fromJson(
        await client.patch('hotel/alert-settings', {'dailyLimit': dailyLimit})
            as Map<String, Object?>,
      );

  @override
  Future<AckStats> ackStats({int days = 7}) async => AckStats.fromJson(
    await client.get('hotel/ack-stats', {'days': '$days'})
        as Map<String, Object?>,
  );

  @override
  Future<List<LateAckStaff>> lateAcks(String month) async {
    final json = await client.get('hotel/ack-stats/late', {
      'month': month,
    }) as Map<String, Object?>;
    return (json['staff'] as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(LateAckStaff.fromJson)
        .toList();
  }

  @override
  Future<void> addAlertContact({
    required String label,
    required String phone,
  }) => client.post('alert-contacts', {'label': label, 'phone': phone});

  @override
  Future<void> removeAlertContact(String id) =>
      client.delete('alert-contacts/$id');

  @override
  Future<List<Area>> areas() async =>
      (await client.get('areas') as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(Area.fromJson)
          .toList();

  @override
  Future<HotelArea> hotelArea() async => HotelArea.fromJson(
    await client.get('hotel/area') as Map<String, Object?>,
  );

  @override
  Future<HotelArea> assignHotelArea(String areaId) async => HotelArea.fromJson(
    await client.put('hotel/area', {'areaId': areaId}) as Map<String, Object?>,
  );

  @override
  Future<HotelArea> unassignHotelArea() async => HotelArea.fromJson(
    await client.delete('hotel/area') as Map<String, Object?>,
  );

  @override
  Future<List<NonRefundableChannel>> nonRefundableChannels() async =>
      (await client.get('hotel/non-refundable-channels') as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(NonRefundableChannel.fromJson)
          .toList();

  @override
  Future<NonRefundableChannel> updateNonRefundableChannel(
    String code, {
    required bool enabled,
  }) async => NonRefundableChannel.fromJson(
    await client.put('hotel/non-refundable-channels/$code', {
      'enabled': enabled,
    }) as Map<String, Object?>,
  );
}
