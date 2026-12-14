import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/exceptions.dart';

/// Gọi HTTP/JSON tới backend và đổi mọi lỗi sang lỗi của app.
///
/// Không ghi log, và lỗi ném ra không kèm địa chỉ hay dữ liệu gửi đi (có biệt
/// danh của khách). Chưa gửi thông tin định danh nào: cách khách đăng nhập
/// chưa chốt.
class ApiClient {
  ApiClient({
    required this.baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
  }) : _http = client ?? http.Client();

  final Uri baseUrl;
  final Duration timeout;
  final http.Client _http;

  /// [path] bắt đầu bằng '/', nối sau đường dẫn của [baseUrl].
  Uri _uri(String path, [Map<String, String>? query]) {
    final base = baseUrl.path.endsWith('/')
        ? baseUrl.path.substring(0, baseUrl.path.length - 1)
        : baseUrl.path;
    return baseUrl.replace(path: '$base$path', queryParameters: query);
  }

  Future<Object?> get(String path, {Map<String, String>? query}) =>
      _send(() => _http.get(_uri(path, query)));

  Future<Object?> post(String path, {Object? body}) => _send(
    () => _http.post(
      _uri(path),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(body ?? const <String, Object?>{}),
    ),
  );

  /// `GET /health`, API công khai duy nhất mà app Khách dùng được lúc này.
  Future<bool> health() async {
    final body = await get('/health');
    return body is Map && body['status'] == 'ok';
  }

  Future<Object?> _send(Future<http.Response> Function() request) async {
    final http.Response response;
    try {
      response = await request().timeout(timeout);
    } on TimeoutException {
      throw const NetworkException();
    } on Exception {
      // Mất mạng, sai chứng chỉ, máy chủ không nghe... Không giữ lỗi gốc vì nó
      // chứa địa chỉ kèm tham số.
      throw const NetworkException();
    }

    final Object? body;
    try {
      body = response.bodyBytes.isEmpty
          ? null
          : jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw ServerException(response.statusCode);
    }
    final status = response.statusCode;
    if (status >= 200 && status < 300) return body;
    // Lỗi 4xx của backend là câu tiếng Việt viết cho người dùng; 5xx thì không.
    final message = body is Map ? body['message'] : null;
    throw ServerException(
      status,
      status < 500 && message is String ? message : null,
    );
  }

  void close() => _http.close();
}
