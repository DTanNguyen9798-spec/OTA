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

  Map<String, Object?> toJson() => {
    'maxHours': maxHours,
    'bookableDays': bookableDays,
    'dayLastStartHour': dayLastStartHour,
  };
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

/// Cài đặt khách sạn. Lỗi ném [ApiException]. Không ghi log: body có số điện thoại.
abstract interface class HotelSettingsApi {
  Future<BookingRules> bookingRules();
  Future<BookingRules> updateBookingRules(BookingRules rules);

  /// Phút dọn phòng giữa hai khách (backend `hotel/cleaning`).
  Future<int> cleaningMinutes();
  Future<int> updateCleaningMinutes(int minutes);

  /// Nút ẩn danh thông tin khách của khách sạn.
  Future<GuestPrivacy> guestPrivacy();
  Future<GuestPrivacy> updateGuestPrivacy({required bool anonymous});
  Future<AlertContactList> alertContacts();

  /// [phone] gửi thẳng lên máy chủ, không giữ lại ở app.
  Future<void> addAlertContact({required String label, required String phone});
  Future<void> removeAlertContact(String id);
}

class HttpHotelSettingsApi implements HotelSettingsApi {
  HttpHotelSettingsApi(this.client);

  final ApiClient client;

  @override
  Future<BookingRules> bookingRules() async => BookingRules.fromJson(
    await client.get('hotel/booking-rules') as Map<String, Object?>,
  );

  @override
  Future<BookingRules> updateBookingRules(BookingRules rules) async =>
      BookingRules.fromJson(
        await client.patch('hotel/booking-rules', rules.toJson())
            as Map<String, Object?>,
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
  Future<void> addAlertContact({
    required String label,
    required String phone,
  }) => client.post('alert-contacts', {'label': label, 'phone': phone});

  @override
  Future<void> removeAlertContact(String id) =>
      client.delete('alert-contacts/$id');
}
