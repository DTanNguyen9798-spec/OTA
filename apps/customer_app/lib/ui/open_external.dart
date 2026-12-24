import 'package:url_launcher/url_launcher.dart';

/// Mở [url] bằng ứng dụng ngoài. `false`: máy không mở được.
Future<bool> openExternal(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);
