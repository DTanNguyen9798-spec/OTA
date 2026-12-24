import 'api_client.dart';

/// Toạ độ (WGS84) của tâm khu vực hoặc khách sạn. Cả hai null nghĩa là chưa có, hoặc xoá khi gửi.
typedef AreaCenter = ({double? lat, double? lng});

const AreaCenter noAreaCenter = (lat: null, lng: null);

/// Khu vực chung (`GET /platform/areas`), xếp theo thứ tự rồi tên.
class Area {
  const Area({
    required this.id,
    required this.name,
    required this.sortOrder,
    this.center = noAreaCenter,
  });

  factory Area.fromJson(Map<String, Object?> json) => Area(
    id: json['id'] as String,
    name: json['name'] as String,
    sortOrder: (json['sortOrder'] as num).toInt(),
    center: (
      lat: (json['centerLat'] as num?)?.toDouble(),
      lng: (json['centerLng'] as num?)?.toDouble(),
    ),
  );

  final String id;
  final String name;
  final int sortOrder;
  final AreaCenter center;
}

/// Khách sạn, toạ độ, địa chỉ, số điện thoại (`GET /platform/hotels`), xếp theo tên.
class HotelLocation {
  const HotelLocation({
    required this.code,
    required this.name,
    required this.areaName,
    this.location = noAreaCenter,
    this.address,
    this.phone,
  });

  factory HotelLocation.fromJson(Map<String, Object?> json) => HotelLocation(
    code: json['code'] as String,
    name: json['name'] as String,
    areaName: json['areaName'] as String?,
    location: (
      lat: (json['lat'] as num?)?.toDouble(),
      lng: (json['lng'] as num?)?.toDouble(),
    ),
    address: json['address'] as String?,
    // Máy chủ cũ không trả: null.
    phone: json['phone'] as String?,
  );

  final String code;
  final String name;

  /// `null` = Chủ chưa gán khu vực, app Khách chưa hiện khách sạn này.
  final String? areaName;
  final AreaCenter location;

  /// Địa chỉ app Khách hiện cho khách. `null` = chưa nhập.
  final String? address;

  /// Số công khai cho nút Gọi ở app Khách, chỉ gồm chữ số. `null` = chưa nhập.
  final String? phone;
}

/// Độ dài tối đa của địa chỉ khách sạn (backend `HOTEL_ADDRESS_MAX`).
const hotelAddressMax = 300;

/// Thứ tự khu vực: số nguyên 0..10000 (backend `AREA_SORT_ORDER_MAX`).
const areaSortOrderMax = 10000;

/// Kênh bán (`GET /platform/channels`): kênh đang bật trước, rồi theo tên.
class Channel {
  const Channel({
    required this.code,
    required this.name,
    required this.hasExternalCode,
    required this.isActive,
    required this.system,
    this.isMessaging = false,
  });

  factory Channel.fromJson(Map<String, Object?> json) => Channel(
    code: json['code'] as String,
    name: json['name'] as String,
    hasExternalCode: json['hasExternalCode'] as bool,
    // Máy chủ bản cũ chưa gửi: coi như không phải kênh nhắn tin (chỉ để hiện).
    isMessaging: json['isMessaging'] as bool? ?? false,
    isActive: json['isActive'] as bool,
    system: json['system'] as bool,
  );

  /// Không đổi được sau khi tạo.
  final String code;
  final String name;

  /// Kênh có cấp mã đơn (G2J, EZ...). Chỉ đặt lúc tạo.
  final bool hasExternalCode;

  /// Kênh nhắn tin (Zalo, Facebook...): khách trả thẳng khách sạn, đối soát như Zalo.
  /// Chỉ đặt lúc tạo: đổi sau làm lệch số đối soát kỳ cũ.
  final bool isMessaging;

  /// Tắt thì không nhận booking mới; booking đã có vẫn chạy.
  final bool isActive;

  /// Kênh app Khách và tại quầy: luôn bật.
  final bool system;
}

/// Mã kênh mới: 2..32 ký tự a-z, 0-9, `_`, bắt đầu bằng chữ (khớp backend).
final channelCodePattern = RegExp(r'^[a-z][a-z0-9_]{1,31}$');

/// Mã khách sạn (như lúc đăng nhập): 2..16 chữ hoa hoặc số, bắt đầu bằng chữ.
/// Máy chủ cắt khoảng trắng và viết hoa trước khi kiểm; web làm giống vậy.
final hotelCodePattern = RegExp(r'^[A-Z][A-Z0-9]{1,15}$');

/// Kỳ đối soát kênh (backend `SETTLEMENT_CYCLES`).
const settlementCycles = ['semi_monthly', 'monthly'];

/// Trần khớp `createChannelTermsSchema` của backend.
const commissionBpsMax = 10000;
const serviceFeeVndMax = 1000000000;
const freeCancelMinutesMax = 2147483647;

/// Một dòng điều khoản kênh của khách sạn. Trường `null` = chưa biết.
class ChannelTerms {
  const ChannelTerms({
    required this.channelCode,
    required this.channelName,
    required this.effectiveFrom,
    required this.commissionBps,
    required this.serviceFeeVnd,
    required this.settlementCycle,
    required this.freeCancelMinutes,
    required this.current,
  });

  factory ChannelTerms.fromJson(Map<String, Object?> json) => ChannelTerms(
    channelCode: json['channelCode'] as String,
    channelName: json['channelName'] as String,
    effectiveFrom: json['effectiveFrom'] as String,
    commissionBps: (json['commissionBps'] as num?)?.toInt(),
    serviceFeeVnd: (json['serviceFeeVnd'] as num?)?.toInt(),
    settlementCycle: json['settlementCycle'] as String?,
    freeCancelMinutes: (json['freeCancelMinutes'] as num?)?.toInt(),
    current: json['current'] as bool,
  );

  final String channelCode;
  final String channelName;

  /// `YYYY-MM-DD`, theo ngày của khách sạn.
  final String effectiveFrom;

  /// Phần vạn: 1620 = 16,2%.
  final int? commissionBps;

  /// Phí mỗi booking, chỉ tính khi khách trả tiền tại khách sạn.
  final int? serviceFeeVnd;

  /// `semi_monthly` hoặc `monthly`.
  final String? settlementCycle;

  /// Huỷ miễn phí tới trước giờ vào bao nhiêu phút. 0 = tới đúng giờ vào.
  final int? freeCancelMinutes;

  /// Dòng đang áp dụng hôm nay của kênh đó.
  final bool current;
}

/// `GET /platform/hotels/:hotelCode/channel-terms`.
class HotelChannelTerms {
  const HotelChannelTerms({
    required this.hotelCode,
    required this.hotelName,
    required this.today,
    required this.terms,
  });

  factory HotelChannelTerms.fromJson(Map<String, Object?> json) =>
      HotelChannelTerms(
        hotelCode: json['hotelCode'] as String,
        hotelName: json['hotelName'] as String,
        today: json['today'] as String,
        terms: [
          for (final item in json['terms'] as List<Object?>)
            ChannelTerms.fromJson(item as Map<String, Object?>),
        ],
      );

  final String hotelCode;
  final String hotelName;

  /// Hôm nay theo múi giờ khách sạn (`YYYY-MM-DD`). Dòng mới phải sau ngày này.
  final String today;

  /// Theo kênh, rồi ngày hiệu lực mới nhất trước.
  final List<ChannelTerms> terms;
}

/// Thư kênh cần xem tay mà máy chủ không nhận ra khách sạn
/// (`GET /platform/inbound-emails`). API không trả tiêu đề hay nội dung thư.
class InboundEmail {
  const InboundEmail({
    required this.id,
    required this.receivedAt,
    required this.sender,
    required this.messageId,
    required this.reason,
    this.handledAt,
  });

  factory InboundEmail.fromJson(Map<String, Object?> json) => InboundEmail(
    id: json['id'] as String,
    receivedAt: DateTime.parse(json['receivedAt'] as String),
    sender: json['sender'] as String?,
    messageId: json['messageId'] as String,
    reason: json['reason'] as String,
    handledAt: switch (json['handledAt']) {
      final String value => DateTime.parse(value),
      _ => null,
    },
  );

  final String id;
  final DateTime receivedAt;

  /// Địa chỉ người gửi: dữ liệu cá nhân, không ghi log.
  final String? sender;

  /// Để tìm thư gốc trong hộp thư (Gmail: `rfc822msgid:<mã>`).
  final String messageId;
  final String reason;

  /// `null` = chưa xử lý.
  final DateTime? handledAt;
}

/// Trạng thái thư để lọc (backend `INBOUND_EMAIL_STATUSES`).
enum InboundEmailStatus {
  needsManual('needs_manual'),
  handled('handled');

  const InboundEmailStatus(this.code);

  final String code;
}

/// Máy chủ có đang đọc được hộp thư kênh không (backend `MailboxStatus`).
/// `lastReadAt` null = chưa đọc được lần nào. `misconfigured`: cấu hình hộp thư
/// trên máy chủ điền dở hoặc sai nên không đọc.
typedef MailboxStatus = ({
  bool stuck,
  DateTime? lastReadAt,
  bool misconfigured,
});

/// Máy chủ trả tối đa chừng này thư (backend `INBOUND_EMAIL_LIMIT`).
const inboundEmailLimit = 200;

/// Backend `EXTERNAL_ROOM_NAME_MAX`.
const externalRoomNameMax = 200;

/// Hạng phòng của khách sạn, để chọn khi khai ánh xạ.
typedef RoomTypeRef = ({String code, String name});

/// Một tên hạng phòng của kênh đã ánh xạ sang hạng phòng khách sạn.
class ChannelRoomMap {
  const ChannelRoomMap({
    required this.id,
    required this.channelCode,
    required this.channelName,
    required this.externalName,
    required this.roomTypeCode,
    required this.roomTypeName,
  });

  factory ChannelRoomMap.fromJson(Map<String, Object?> json) => ChannelRoomMap(
    id: json['id'] as String,
    channelCode: json['channelCode'] as String,
    channelName: json['channelName'] as String,
    externalName: json['externalName'] as String,
    roomTypeCode: json['roomTypeCode'] as String,
    roomTypeName: json['roomTypeName'] as String,
  );

  final String id;
  final String channelCode;
  final String channelName;

  /// Tên hạng phòng trong email của kênh.
  final String externalName;
  final String roomTypeCode;
  final String roomTypeName;
}

/// `GET /platform/hotels/:hotelCode/channel-room-map`.
class HotelChannelRoomMap {
  const HotelChannelRoomMap({
    required this.hotelCode,
    required this.hotelName,
    required this.roomTypes,
    required this.maps,
  });

  factory HotelChannelRoomMap.fromJson(Map<String, Object?> json) =>
      HotelChannelRoomMap(
        hotelCode: json['hotelCode'] as String,
        hotelName: json['hotelName'] as String,
        roomTypes: [
          for (final item in json['roomTypes'] as List<Object?>)
            (
              code: (item as Map<String, Object?>)['code'] as String,
              name: item['name'] as String,
            ),
        ],
        maps: [
          for (final item in json['maps'] as List<Object?>)
            ChannelRoomMap.fromJson(item as Map<String, Object?>),
        ],
      );

  final String hotelCode;
  final String hotelName;
  final List<RoomTypeRef> roomTypes;

  /// Theo kênh, rồi tên.
  final List<ChannelRoomMap> maps;
}

/// Trần khớp backend `createChannelSenderSchema`.
const senderAddressMax = 254;
const dkimDomainMax = 253;

/// Địa chỉ email mà kênh dùng để gửi booking (`GET /platform/channel-senders`).
class ChannelSender {
  const ChannelSender({
    required this.id,
    required this.channelCode,
    required this.channelName,
    required this.address,
    required this.dkimDomain,
    required this.isActive,
  });

  factory ChannelSender.fromJson(Map<String, Object?> json) => ChannelSender(
    id: json['id'] as String,
    channelCode: json['channelCode'] as String,
    channelName: json['channelName'] as String,
    address: json['address'] as String,
    dkimDomain: json['dkimDomain'] as String,
    isActive: json['isActive'] as bool,
  );

  final String id;
  final String channelCode;
  final String channelName;

  /// Không đổi được sau khi khai.
  final String address;

  /// Tên miền ký DKIM của thư.
  final String dkimDomain;
  final bool isActive;
}

/// Số dòng nhật ký mỗi trang (máy chủ nhận tối đa 200).
const auditLogPageSize = 50;

/// Một dòng nhật ký quản trị hệ thống (`GET /platform/audit-log`).
class PlatformAuditEntry {
  const PlatformAuditEntry({
    required this.id,
    required this.at,
    required this.action,
    required this.actorCode,
    required this.targetType,
    required this.targetId,
  });

  factory PlatformAuditEntry.fromJson(Map<String, Object?> json) =>
      PlatformAuditEntry(
        id: json['id'] as String,
        at: DateTime.parse(json['at'] as String),
        action: json['action'] as String,
        actorCode: json['actorCode'] as String?,
        targetType: json['targetType'] as String?,
        targetId: json['targetId'] as String?,
      );

  final String id;
  final DateTime at;
  final String action;

  /// Mã quản trị viên; `null` = lệnh chạy trên máy chủ.
  final String? actorCode;

  /// Cùng có hoặc cùng `null` với [targetId].
  final String? targetType;
  final String? targetId;
}

/// API quản trị hệ thống mà web dùng. Quyền thật do máy chủ kiểm.
abstract interface class AdminApi {
  /// Mới nhất trước, mỗi lần [auditLogPageSize] dòng. [before] là id dòng cuối
  /// trang trước.
  Future<List<PlatformAuditEntry>> auditLog({String? before});

  /// Nút "Ẩn danh thông tin khách trong app Khách" (`platform_settings`).
  Future<bool> guestAppAnonymous();
  Future<bool> setGuestAppAnonymous(bool anonymous);

  /// Mở chặn máy khách đặt ảo: xoá các lượt không đến đang bị đếm của máy đã
  /// đặt đơn này. Trả số lượt vừa xoá. Không có đơn: 404 `booking_not_found`;
  /// đơn không từ app Khách: 409 `not_guest_app_booking`.
  Future<int> unblockGuestDevice({
    required String hotelCode,
    required String bookingCode,
  });

  Future<List<Area>> areas();
  Future<Area> createArea({
    required String name,
    required int sortOrder,
    AreaCenter center,
  });

  /// Chỉ gửi trường có giá trị.
  Future<Area> updateArea(
    String id, {
    String? name,
    int? sortOrder,
    AreaCenter? center,
  });

  /// Chỉ xoá được khu vực chưa gắn khách sạn nào; còn gắn thì máy chủ trả 409
  /// `area_in_use`.
  Future<void> deleteArea(String id);

  Future<List<HotelLocation>> hotels();

  /// Đặt toạ độ khách sạn; null là giữ nguyên, [noAreaCenter] là xoá. [address],
  /// [phone]: null là giữ nguyên, chuỗi rỗng là xoá. Gửi lại cũng an toàn.
  Future<HotelLocation> setHotelLocation(
    String hotelCode,
    AreaCenter? location, {
    String? address,
    String? phone,
  });

  Future<List<Channel>> channels();
  Future<Channel> createChannel({
    required String code,
    required String name,
    required bool hasExternalCode,
    required bool isMessaging,
  });

  /// Chỉ gửi trường có giá trị. Không đổi được mã, "có mã đơn" hay "kênh nhắn tin";
  /// không xoá.
  Future<Channel> updateChannel(String code, {String? name, bool? isActive});

  Future<HotelChannelTerms> channelTerms(String hotelCode);

  /// Thêm một dòng từ [effectiveFrom] (phải sau hôm nay của khách sạn). Gửi đủ
  /// các trường, `null` = chưa biết. Không sửa, không xoá được.
  Future<ChannelTerms> createChannelTerms(
    String hotelCode, {
    required String channelCode,
    required String effectiveFrom,
    required int? commissionBps,
    required int? serviceFeeVnd,
    required String? settlementCycle,
    required int? freeCancelMinutes,
  });

  /// Thư chờ xem tay: mới trước. Thư đã xử lý: mới xử lý trước.
  Future<List<InboundEmail>> inboundEmails(InboundEmailStatus status);

  /// Chưa cấu hình hộp thư thì `stuck` luôn false.
  Future<MailboxStatus> mailboxStatus();

  /// Đánh dấu thư đã xử lý. Gửi lại cũng an toàn; không hoàn tác được.
  Future<void> handleInboundEmail(String id);

  Future<HotelChannelRoomMap> channelRoomMap(String hotelCode);

  /// Tên đã khai cho kênh đó: 409 `room_name_taken`.
  Future<ChannelRoomMap> createChannelRoomMap(
    String hotelCode, {
    required String channelCode,
    required String externalName,
    required String roomTypeCode,
  });

  /// Chỉ đổi được hạng phòng. Sai tên hoặc kênh thì xoá rồi khai lại.
  Future<ChannelRoomMap> updateChannelRoomMap(
    String hotelCode,
    String id, {
    required String roomTypeCode,
  });

  Future<void> deleteChannelRoomMap(String hotelCode, String id);

  /// Theo tên kênh; trong một kênh thì dòng đang bật trước.
  Future<List<ChannelSender>> channelSenders();

  /// Địa chỉ đã khai cho kênh đó, kể cả đang tắt: 409 `sender_taken`.
  Future<ChannelSender> createChannelSender({
    required String channelCode,
    required String address,
    required String dkimDomain,
  });

  /// Chỉ gửi trường có giá trị. Không đổi được kênh, địa chỉ; không xoá.
  Future<ChannelSender> updateChannelSender(
    String id, {
    String? dkimDomain,
    bool? isActive,
  });
}

class HttpAdminApi implements AdminApi {
  HttpAdminApi(this.client);

  final ApiClient client;

  @override
  Future<List<PlatformAuditEntry>> auditLog({String? before}) async => [
    for (final item in await client.get('platform/audit-log', {
      'limit': '$auditLogPageSize',
      'before': ?before,
    }) as List<Object?>)
      PlatformAuditEntry.fromJson(item as Map<String, Object?>),
  ];

  @override
  Future<bool> guestAppAnonymous() async =>
      _anonymous(await client.get('platform/guest-privacy'));

  @override
  Future<bool> setGuestAppAnonymous(bool anonymous) async => _anonymous(
    await client.patch('platform/guest-privacy', {'anonymous': anonymous}),
  );

  @override
  Future<int> unblockGuestDevice({
    required String hotelCode,
    required String bookingCode,
  }) async {
    final json = await client.post('platform/guest-devices/unblock', {
      'hotelCode': hotelCode,
      'bookingCode': bookingCode,
    }) as Map<String, Object?>;
    return (json['noShows'] as num).toInt();
  }

  @override
  Future<List<Area>> areas() async => [
    for (final item in await client.get('platform/areas') as List<Object?>)
      Area.fromJson(item as Map<String, Object?>),
  ];

  @override
  Future<Area> createArea({
    required String name,
    required int sortOrder,
    AreaCenter center = noAreaCenter,
  }) async => Area.fromJson(
    await client.post('platform/areas', {
      'name': name,
      'sortOrder': sortOrder,
      if (center != noAreaCenter) ...{
        'centerLat': center.lat,
        'centerLng': center.lng,
      },
    }) as Map<String, Object?>,
  );

  @override
  Future<Area> updateArea(
    String id, {
    String? name,
    int? sortOrder,
    AreaCenter? center,
  }) async => Area.fromJson(
    await client.patch('platform/areas/${Uri.encodeComponent(id)}', {
      'name': ?name,
      'sortOrder': ?sortOrder,
      if (center != null) ...{'centerLat': center.lat, 'centerLng': center.lng},
    }) as Map<String, Object?>,
  );

  @override
  Future<void> deleteArea(String id) async {
    await client.delete('platform/areas/${Uri.encodeComponent(id)}');
  }

  @override
  Future<List<HotelLocation>> hotels() async => [
    for (final item in await client.get('platform/hotels') as List<Object?>)
      HotelLocation.fromJson(item as Map<String, Object?>),
  ];

  @override
  Future<HotelLocation> setHotelLocation(
    String hotelCode,
    AreaCenter? location, {
    String? address,
    String? phone,
  }) async => HotelLocation.fromJson(
    await client.put(
      'platform/hotels/${Uri.encodeComponent(hotelCode)}/location',
      {
        // Không dùng `?location?.lat`: null phải được gửi đi, nghĩa là xoá.
        if (location != null) ...{'lat': location.lat, 'lng': location.lng},
        'address': ?address,
        'phone': ?phone,
      },
    ) as Map<String, Object?>,
  );

  @override
  Future<List<Channel>> channels() async => [
    for (final item in await client.get('platform/channels') as List<Object?>)
      Channel.fromJson(item as Map<String, Object?>),
  ];

  @override
  Future<Channel> createChannel({
    required String code,
    required String name,
    required bool hasExternalCode,
    required bool isMessaging,
  }) async => Channel.fromJson(
    await client.post('platform/channels', {
      'code': code,
      'name': name,
      'hasExternalCode': hasExternalCode,
      'isMessaging': isMessaging,
    }) as Map<String, Object?>,
  );

  @override
  Future<Channel> updateChannel(
    String code, {
    String? name,
    bool? isActive,
  }) async => Channel.fromJson(
    await client.patch('platform/channels/${Uri.encodeComponent(code)}', {
      'name': ?name,
      'isActive': ?isActive,
    }) as Map<String, Object?>,
  );

  @override
  Future<HotelChannelTerms> channelTerms(String hotelCode) async =>
      HotelChannelTerms.fromJson(
        await client.get(_termsPath(hotelCode)) as Map<String, Object?>,
      );

  @override
  Future<ChannelTerms> createChannelTerms(
    String hotelCode, {
    required String channelCode,
    required String effectiveFrom,
    required int? commissionBps,
    required int? serviceFeeVnd,
    required String? settlementCycle,
    required int? freeCancelMinutes,
  }) async => ChannelTerms.fromJson(
    // Không dùng `'x': ?x`: máy chủ đòi đủ trường, null là "chưa biết".
    await client.post(_termsPath(hotelCode), {
      'channelCode': channelCode,
      'effectiveFrom': effectiveFrom,
      'commissionBps': commissionBps,
      'serviceFeeVnd': serviceFeeVnd,
      'settlementCycle': settlementCycle,
      'freeCancelMinutes': freeCancelMinutes,
    }) as Map<String, Object?>,
  );

  @override
  Future<List<InboundEmail>> inboundEmails(InboundEmailStatus status) async => [
    for (final item in await client.get('platform/inbound-emails', {
      'status': status.code,
    }) as List<Object?>)
      InboundEmail.fromJson(item as Map<String, Object?>),
  ];

  @override
  Future<MailboxStatus> mailboxStatus() async {
    final json = await client.get(
      'platform/inbound-emails/mailbox',
    ) as Map<String, Object?>;
    return (
      stuck: json['stuck'] as bool,
      misconfigured: json['misconfigured'] as bool? ?? false,
      lastReadAt: switch (json['lastReadAt']) {
        final String value => DateTime.parse(value),
        _ => null,
      },
    );
  }

  @override
  Future<void> handleInboundEmail(String id) async {
    await client.post(
      'platform/inbound-emails/${Uri.encodeComponent(id)}/handled',
    );
  }

  @override
  Future<HotelChannelRoomMap> channelRoomMap(String hotelCode) async =>
      HotelChannelRoomMap.fromJson(
        await client.get(_roomMapPath(hotelCode)) as Map<String, Object?>,
      );

  @override
  Future<ChannelRoomMap> createChannelRoomMap(
    String hotelCode, {
    required String channelCode,
    required String externalName,
    required String roomTypeCode,
  }) async => ChannelRoomMap.fromJson(
    await client.post(_roomMapPath(hotelCode), {
      'channelCode': channelCode,
      'externalName': externalName,
      'roomTypeCode': roomTypeCode,
    }) as Map<String, Object?>,
  );

  @override
  Future<ChannelRoomMap> updateChannelRoomMap(
    String hotelCode,
    String id, {
    required String roomTypeCode,
  }) async => ChannelRoomMap.fromJson(
    await client.patch(
      '${_roomMapPath(hotelCode)}/${Uri.encodeComponent(id)}',
      {'roomTypeCode': roomTypeCode},
    ) as Map<String, Object?>,
  );

  @override
  Future<void> deleteChannelRoomMap(String hotelCode, String id) async {
    await client.delete(
      '${_roomMapPath(hotelCode)}/${Uri.encodeComponent(id)}',
    );
  }

  @override
  Future<List<ChannelSender>> channelSenders() async => [
    for (final item
        in await client.get('platform/channel-senders') as List<Object?>)
      ChannelSender.fromJson(item as Map<String, Object?>),
  ];

  @override
  Future<ChannelSender> createChannelSender({
    required String channelCode,
    required String address,
    required String dkimDomain,
  }) async => ChannelSender.fromJson(
    await client.post('platform/channel-senders', {
      'channelCode': channelCode,
      'address': address,
      'dkimDomain': dkimDomain,
    }) as Map<String, Object?>,
  );

  @override
  Future<ChannelSender> updateChannelSender(
    String id, {
    String? dkimDomain,
    bool? isActive,
  }) async => ChannelSender.fromJson(
    await client.patch('platform/channel-senders/${Uri.encodeComponent(id)}', {
      'dkimDomain': ?dkimDomain,
      'isActive': ?isActive,
    }) as Map<String, Object?>,
  );

  static String _roomMapPath(String hotelCode) =>
      'platform/hotels/${Uri.encodeComponent(hotelCode)}/channel-room-map';

  static String _termsPath(String hotelCode) =>
      'platform/hotels/${Uri.encodeComponent(hotelCode)}/channel-terms';

  static bool _anonymous(Object? json) =>
      (json as Map<String, Object?>)['anonymous'] as bool;
}
