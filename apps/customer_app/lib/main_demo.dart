import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/clock.dart';
import 'data/api/device_key.dart';
import 'data/fake_booking_repository.dart';

/// Bản web xem thử: chỉ dữ liệu mẫu, không gọi máy chủ.
/// `flutter build web --release --no-web-resources-cdn -t lib/main_demo.dart`
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _loadFonts();
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Banner(
        message: 'XEM THỬ',
        location: BannerLocation.topEnd,
        child: CustomerApp(
          repository: FakeBookingRepository(
            clock: systemClock,
            latency: const Duration(milliseconds: 250),
          ),
          clock: systemClock,
          introStore: const SecureSecretStore(),
        ),
      ),
    ),
  );
}

/// Phông đặt cạnh trang (`fonts/`), để không phải tải từ mạng.
Future<void> _loadFonts() async {
  final loader = FontLoader('Roboto');
  for (final weight in const ['Regular', 'Medium', 'Bold']) {
    loader.addFont(
      http
          .readBytes(Uri.base.resolve('fonts/Roboto-$weight.ttf'))
          .then(ByteData.sublistView),
    );
  }
  try {
    await loader.load();
  } on Object {
    // Thiếu phông thì dùng phông mặc định.
  }
}
