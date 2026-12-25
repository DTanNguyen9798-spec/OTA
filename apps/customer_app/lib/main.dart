import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/clock.dart';
import 'data/api/api_booking_repository.dart';
import 'data/api/api_client.dart';
import 'data/api/api_config.dart';
import 'data/api/device_key.dart';
import 'data/fake_booking_repository.dart';

void main() => runApp(_app());

/// Có `--dart-define=API_BASE_URL=...` thì nối backend, không thì dùng dữ liệu mẫu.
CustomerApp _app() {
  final baseUrl = apiBaseUrl();
  if (baseUrl == null) {
    return CustomerApp(
      repository: FakeBookingRepository(
        clock: systemClock,
        latency: const Duration(milliseconds: 250),
      ),
      clock: systemClock,
      introStore: const SecureSecretStore(),
    );
  }
  // Máy đặt sai giờ thì theo giờ máy chủ.
  final clock = ServerClock();
  return CustomerApp(
    repository: ApiBookingRepository(
      api: ApiClient(
        baseUrl: baseUrl,
        deviceKey: DeviceKey(const SecureSecretStore()),
        onServerTime: clock.observe,
      ),
      clock: clock.call,
    ),
    clock: clock.call,
    clockChanges: clock,
    introStore: const SecureSecretStore(),
  );
}
