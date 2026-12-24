/// Bản xem thử không cần máy chủ: giao diện thật, dữ liệu giả trong bộ nhớ.
/// `flutter build web --release --no-web-resources-cdn -t lib/main_demo.dart`
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'demo/demo_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _loadFonts();
  runApp(
    createDemoApp(await rootBundle.loadString('assets/demo/demo_data.json')),
  );
}

/// Phông đặt cạnh index.html. Thiếu file thì vẫn còn phông đóng gói sẵn.
Future<void> _loadFonts() async {
  if (!kIsWeb) return;
  final loader = FontLoader('Roboto');
  var found = false;
  for (final weight in const ['Regular', 'Medium', 'Bold']) {
    try {
      final response = await http.get(
        Uri.base.resolve('fonts/Roboto-$weight.ttf'),
      );
      // Máy chủ tĩnh có thể trả index.html (200) cho file không có.
      final type = response.headers['content-type'] ?? '';
      if (response.statusCode != 200 || type.contains('html')) continue;
      loader.addFont(Future.value(ByteData.sublistView(response.bodyBytes)));
      found = true;
    } on Exception {
      // Bỏ qua.
    }
  }
  if (!found) return;
  try {
    await loader.load();
  } catch (_) {}
}
