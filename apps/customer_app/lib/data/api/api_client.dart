import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../../domain/exceptions.dart';
import 'device_key.dart';

/// Gọi HTTP/JSON tới backend và đổi mọi lỗi sang lỗi của app.
///
/// Không ghi log, và lỗi ném ra không kèm địa chỉ hay dữ liệu gửi đi (có biệt
/// danh của khách). Mã máy chỉ gửi ở lời gọi đặt `identify`
/// hoặc `identifyIfPossible`.
class ApiClient {
  ApiClient({
    required this.baseUrl,
    http.Client? client,
    this.deviceKey,
    this.onServerTime,
    this.timeout = const Duration(seconds: 10),
  }) : _http = client ?? http.Client();

  final Uri baseUrl;
  final Duration timeout;
  final DeviceKey? deviceKey;

  /// Nhận giờ máy chủ (header `Date`) của mỗi phản hồi JSON, để chỉnh đồng hồ.
  final void Function(DateTime instant)? onServerTime;

  /// Header riêng, không dùng `Authorization` để khỏi lẫn với phiên nhân viên.
  static const deviceKeyHeader = 'x-device-key';
  final http.Client _http;

  /// [path] bắt đầu bằng '/', nối sau đường dẫn của [baseUrl].
  Uri _uri(String path, [Map<String, String>? query]) {
    final base = baseUrl.path.endsWith('/')
        ? baseUrl.path.substring(0, baseUrl.path.length - 1)
        : baseUrl.path;
    return baseUrl.replace(path: '$base$path', queryParameters: query);
  }

  Future<Object?> get(
    String path, {
    Map<String, String>? query,
    bool identify = false,
    bool identifyIfPossible = false,
  }) async {
    final headers = identifyIfPossible
        ? await _headersIfPossible()
        : await _headers(identify);
    return _send(() => _http.get(_uri(path, query), headers: headers));
  }

  Future<Object?> post(
    String path, {
    Object? body,
    bool identify = false,
  }) async {
    final headers = {
      'content-type': 'application/json',
      ...await _headers(identify),
    };
    return _send(
      () => _http.post(
        _uri(path),
        headers: headers,
        body: jsonEncode(body ?? const <String, Object?>{}),
      ),
    );
  }

  Future<Object?> delete(String path, {bool identify = false}) async {
    final headers = await _headers(identify);
    return _send(() => _http.delete(_uri(path), headers: headers));
  }

  Future<Map<String, String>> _headers(bool identify) async {
    if (!identify) return const {};
    final key = deviceKey;
    if (key == null) throw StateError('ApiClient chưa có mã máy');
    final String value;
    try {
      // Kho bí mật treo thì báo lỗi; lời gọi chưa được gửi đi.
      value = await key.value().timeout(timeout);
    } on Object {
      // Lỗi gốc của kho bí mật có thể chứa chi tiết của máy: không giữ lại.
      throw const DeviceKeyException();
    }
    return {deviceKeyHeader: value};
  }

  /// Mã máy không bắt buộc: kho mã máy lỗi thì gọi không kèm mã.
  Future<Map<String, String>> _headersIfPossible() async {
    try {
      return await _headers(deviceKey != null);
    } on DeviceKeyException {
      return const {};
    }
  }

  /// `GET /health`: máy chủ có đang chạy không.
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

    final status = response.statusCode;
    // Xét mã trạng thái trước: proxy/CDN có thể trả 429 hoặc 4xx bằng HTML.
    Object? body;
    var jsonOk = true;
    try {
      body = response.bodyBytes.isEmpty
          ? null
          : jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
      jsonOk = false;
    }
    // Trang HTML có thể của Wi-Fi/proxy chen giữa: không tin giờ của nó.
    if (jsonOk) _reportServerTime(response.headers);
    if (status >= 200 && status < 300) {
      if (!jsonOk) throw ServerException(status);
      return body;
    }
    // Giới hạn tần suất do thư viện chặn, câu báo là tiếng Anh.
    if (status == 429) {
      throw const ServerException(
        429,
        'Bạn thao tác quá nhanh, đợi một phút rồi thử lại.',
      );
    }
    // 4xx không phải JSON (proxy/CDN): báo lỗi yêu cầu, không báo máy chủ lỗi.
    if (!jsonOk && status >= 400 && status < 500) {
      throw ServerException(status, 'Yêu cầu không hợp lệ, vui lòng thử lại.');
    }
    if (!jsonOk) throw ServerException(status);
    // Lỗi 4xx khác của backend là câu tiếng Việt viết cho người dùng; 5xx thì không.
    final message = body is Map ? body['message'] : null;
    final errorCode = body is Map ? body['errorCode'] : null;
    throw ServerException(
      status,
      status < 500 && message is String ? message : null,
      errorCode is String ? errorCode : null,
      body is Map ? body['verification'] : null,
    );
  }

  void _reportServerTime(Map<String, String> headers) {
    final date = headers['date'];
    if (onServerTime == null || date == null) return;
    final DateTime sent;
    try {
      sent = parseHttpDate(date);
    } on FormatException {
      return;
    }
    // Phản hồi lấy từ cache mang `Date` cũ: cộng thêm tuổi của nó.
    final age = int.tryParse(headers['age'] ?? '') ?? 0;
    // Tuổi âm hoặc quá một ngày là header hỏng: không lấy giờ từ phản hồi này.
    if (age < 0 || age > Duration.secondsPerDay) return;
    onServerTime!(sent.add(Duration(seconds: age)));
  }

  void close() => _http.close();
}
