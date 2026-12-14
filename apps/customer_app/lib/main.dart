import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/clock.dart';
import 'data/api/api_booking_repository.dart';
import 'data/api/api_client.dart';
import 'data/api/api_config.dart';
import 'data/api/device_key.dart';
import 'data/booking_repository.dart';
import 'data/fake_booking_repository.dart';

void main() {
  runApp(CustomerApp(repository: _repository(), clock: systemClock));
}

/// Có `--dart-define=API_BASE_URL=...` thì nối backend, không thì dùng dữ liệu mẫu.
BookingRepository _repository() {
  final baseUrl = apiBaseUrl();
  if (baseUrl == null) {
    return FakeBookingRepository(
      clock: systemClock,
      latency: const Duration(milliseconds: 250),
    );
  }
  return ApiBookingRepository(
    api: ApiClient(
      baseUrl: baseUrl,
      deviceKey: DeviceKey(const SecureSecretStore()),
    ),
    clock: systemClock,
  );
}
