import 'api_client.dart';

/// Khu vực chung (`GET /platform/areas`), xếp theo thứ tự rồi tên.
class Area {
  const Area({required this.id, required this.name, required this.sortOrder});

  factory Area.fromJson(Map<String, Object?> json) => Area(
    id: json['id'] as String,
    name: json['name'] as String,
    sortOrder: (json['sortOrder'] as num).toInt(),
  );

  final String id;
  final String name;
  final int sortOrder;
}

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
  });

  factory Channel.fromJson(Map<String, Object?> json) => Channel(
    code: json['code'] as String,
    name: json['name'] as String,
    hasExternalCode: json['hasExternalCode'] as bool,
    isActive: json['isActive'] as bool,
    system: json['system'] as bool,
  );

  /// Không đổi được sau khi tạo.
  final String code;
  final String name;

  /// Kênh có cấp mã đơn (G2J, EZ...). Chỉ đặt lúc tạo.
  final bool hasExternalCode;

  /// Tắt thì không nhận booking mới; booking đã có vẫn chạy.
  final bool isActive;

  /// Kênh app Khách và tại quầy: luôn bật.
  final bool system;
}

/// Mã kênh mới: 2..32 ký tự a-z, 0-9, `_`, bắt đầu bằng chữ (khớp backend).
final channelCodePattern = RegExp(r'^[a-z][a-z0-9_]{1,31}$');

/// API quản trị hệ thống mà web dùng. Quyền thật do máy chủ kiểm.
abstract interface class AdminApi {
  /// Nút "Ẩn danh thông tin khách trong app Khách" (`platform_settings`).
  Future<bool> guestAppAnonymous();
  Future<bool> setGuestAppAnonymous(bool anonymous);

  Future<List<Area>> areas();
  Future<Area> createArea({required String name, required int sortOrder});

  /// Chỉ gửi trường có giá trị.
  Future<Area> updateArea(String id, {String? name, int? sortOrder});

  Future<List<Channel>> channels();
  Future<Channel> createChannel({
    required String code,
    required String name,
    required bool hasExternalCode,
  });

  /// Chỉ gửi trường có giá trị. Không đổi được mã hay "có mã đơn"; không xoá.
  Future<Channel> updateChannel(String code, {String? name, bool? isActive});
}

class HttpAdminApi implements AdminApi {
  HttpAdminApi(this.client);

  final ApiClient client;

  @override
  Future<bool> guestAppAnonymous() async =>
      _anonymous(await client.get('platform/guest-privacy'));

  @override
  Future<bool> setGuestAppAnonymous(bool anonymous) async => _anonymous(
    await client.patch('platform/guest-privacy', {'anonymous': anonymous}),
  );

  @override
  Future<List<Area>> areas() async => [
    for (final item in await client.get('platform/areas') as List<Object?>)
      Area.fromJson(item as Map<String, Object?>),
  ];

  @override
  Future<Area> createArea({
    required String name,
    required int sortOrder,
  }) async => Area.fromJson(
    await client.post('platform/areas', {'name': name, 'sortOrder': sortOrder})
        as Map<String, Object?>,
  );

  @override
  Future<Area> updateArea(String id, {String? name, int? sortOrder}) async =>
      Area.fromJson(
        await client.patch('platform/areas/${Uri.encodeComponent(id)}', {
          'name': ?name,
          'sortOrder': ?sortOrder,
        }) as Map<String, Object?>,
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
  }) async => Channel.fromJson(
    await client.post('platform/channels', {
      'code': code,
      'name': name,
      'hasExternalCode': hasExternalCode,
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

  static bool _anonymous(Object? json) =>
      (json as Map<String, Object?>)['anonymous'] as bool;
}
