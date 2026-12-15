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

/// API quản trị hệ thống mà web dùng. Quyền thật do máy chủ kiểm.
abstract interface class AdminApi {
  /// Nút "Ẩn danh thông tin khách trong app Khách" (`platform_settings`).
  Future<bool> guestAppAnonymous();
  Future<bool> setGuestAppAnonymous(bool anonymous);

  Future<List<Area>> areas();
  Future<Area> createArea({required String name, required int sortOrder});

  /// Chỉ gửi trường có giá trị.
  Future<Area> updateArea(String id, {String? name, int? sortOrder});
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

  static bool _anonymous(Object? json) =>
      (json as Map<String, Object?>)['anonymous'] as bool;
}
