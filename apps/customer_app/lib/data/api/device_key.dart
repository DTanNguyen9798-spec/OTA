import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Nơi cất bí mật trên máy. Tách ra để test không cần thiết bị.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Keystore (Android) / Keychain (iOS). Không chuyển sang máy khác theo bản sao lưu.
class SecureSecretStore implements SecretStore {
  const SecureSecretStore();

  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

/// Mã ẩn danh theo máy, cách định danh khách (chốt 14/12/2026): không tài khoản,
/// không số điện thoại. Mất mã là mất "Đơn của tôi".
///
/// Ai có mã thì xem và huỷ được đơn, nên coi như mật khẩu: không log, không hiện
/// lên màn hình, không đặt vào URL. Không lấy từ mã phần cứng hay quảng cáo.
class DeviceKey {
  DeviceKey(this._store, {Random? random})
    : _random = random ?? Random.secure();

  static const _name = 'device_key';

  final SecretStore _store;
  final Random _random;
  Future<String>? _value;

  /// Lần đầu thì sinh và lưu. Gọi cùng lúc nhiều lần vẫn chỉ ra một mã.
  Future<String> value() => _value ??= _load().onError((Object e, s) {
    _value = null; // Lần sau thử lại.
    Error.throwWithStackTrace(e, s);
  });

  Future<String> _load() async {
    final saved = await _store.read(_name);
    if (saved != null && saved.isNotEmpty) return saved;
    final bytes = List.generate(32, (_) => _random.nextInt(256));
    final created = base64UrlEncode(bytes).replaceAll('=', '');
    // Lưu xong mới dùng, để không có đơn nào gắn với mã sẽ mất.
    await _store.write(_name, created);
    return created;
  }
}
