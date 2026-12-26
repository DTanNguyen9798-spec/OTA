import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Lỗi gọi API. [message] hiển thị thẳng cho người quản trị.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode, this.errorCode});

  final String message;

  /// `null` khi không tới được máy chủ, lúc đó không biết thao tác đã chạy chưa.
  final int? statusCode;
  final String? errorCode;

  bool get isNetwork => statusCode == null;

  /// Máy chủ trả 2xx nhưng body không phải JSON đọc được (thường là sai địa
  /// chỉ, proxy trả trang HTML). Không phải lỗi mạng, nhưng cũng không biết
  /// thao tác đã tới backend thật hay chưa.
  bool get isInvalidResponse => errorCode == invalidResponseCode;

  /// Không biết thao tác đã được ghi hay chưa: nên tải lại trước khi bấm lại. Gồm cả
  /// 5xx: proxy trả 502/504 khi máy chủ có thể đã ghi xong.
  bool get outcomeUnknown =>
      isNetwork || isInvalidResponse || (statusCode ?? 0) >= 500;

  static const invalidResponseCode = 'invalid_response';

  @override
  String toString() => 'ApiException($statusCode)';
}

/// HTTP + JSON tới backend. Không ghi log: body và header chứa token, mật khẩu.
class ApiClient {
  ApiClient(
    this.baseUrl, {
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
  }) : _http = client ?? http.Client();

  final Uri baseUrl;
  final Duration timeout;
  final http.Client _http;

  String? token;

  /// Token đang dùng bị máy chủ từ chối.
  void Function()? onUnauthorized;

  Future<Object?> get(String path, [Map<String, String>? query]) =>
      _send('GET', path, query: query);

  Future<Object?> post(String path, [Map<String, Object?>? body]) =>
      _send('POST', path, body: body);

  Future<Object?> put(String path, Map<String, Object?> body) =>
      _send('PUT', path, body: body);

  Future<Object?> patch(String path, Map<String, Object?> body) =>
      _send('PATCH', path, body: body);

  Future<Object?> delete(String path) => _send('DELETE', path);

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
  }) async {
    var url = baseUrl.resolve(path);
    if (query != null) url = url.replace(queryParameters: query);
    final sentToken = token;
    final request = http.Request(method, url);
    request.headers['accept'] = 'application/json';
    if (sentToken != null) {
      request.headers['authorization'] = 'Bearer $sentToken';
    }
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    final http.Response response;
    try {
      response = await _http
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on Exception {
      throw const ApiException(
        'Không kết nối được máy chủ. Kiểm tra mạng rồi thử lại.',
      );
    }
    final status = response.statusCode;
    final Object? data;
    try {
      data = _decode(response);
    } on FormatException {
      // Đã tới được máy chủ: không phải lỗi mạng, không gọi onUnauthorized.
      throw ApiException(
        'Máy chủ trả dữ liệu không đọc được. Kiểm tra địa chỉ máy chủ '
        'hoặc thử lại sau.',
        statusCode: status,
        errorCode: ApiException.invalidResponseCode,
      );
    }
    if (status >= 200 && status < 300) return data;

    final fields = data is Map<String, Object?> ? data : const {};
    final errorCode = fields['errorCode'] as String?;
    // Phản hồi muộn của phiên cũ không được đá phiên mới ra.
    if (sentToken != null && sentToken == token) {
      if (status == 401) onUnauthorized?.call();
    }
    throw ApiException(
      _messageOf(status, fields['message']),
      statusCode: status,
      errorCode: errorCode,
    );
  }

  static Object? _decode(http.Response response) {
    if (response.bodyBytes.isEmpty) return null;
    try {
      // `response.body` đoán latin1 khi thiếu charset, hỏng tiếng Việt.
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      // Trang lỗi HTML của proxy. Thành công mà không đọc được thì là sai địa chỉ.
      if (response.statusCode >= 200 && response.statusCode < 300) rethrow;
      return null;
    }
  }

  static final _fieldPrefix = RegExp(r'^[a-z][A-Za-z0-9_.]*: ');

  static String _messageOf(int status, Object? message) {
    if (status == 429) return 'Thử quá nhiều lần, đợi một lúc rồi thử lại.';
    if (status >= 500) return 'Máy chủ đang lỗi, thử lại sau ít phút.';
    if (status == 403 &&
        (message == 'Forbidden' || message == 'Forbidden resource')) {
      return 'Tài khoản không có quyền làm việc này.';
    }
    return switch (message) {
      final String text => text,
      // Lỗi kiểm dữ liệu đến dạng "tênTrường: câu báo": người dùng chỉ cần câu báo.
      final List<Object?> list when list.isNotEmpty =>
        list.map((line) => '$line'.replaceFirst(_fieldPrefix, '')).join('\n'),
      _ => 'Máy chủ từ chối yêu cầu (mã $status).',
    };
  }
}
