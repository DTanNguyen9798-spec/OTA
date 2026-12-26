import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

/// Lỗi gọi API. [message] hiển thị thẳng cho lễ tân.
class ApiException implements Exception {
  const ApiException(
    this.message, {
    this.statusCode,
    this.errorCode,
    this.gatewayAfterWrite = false,
  });

  final String message;

  /// `null` khi không tới được máy chủ, lúc đó không biết thao tác đã chạy chưa.
  final int? statusCode;
  final String? errorCode;

  bool get isNetwork => statusCode == null;

  /// Máy chủ trả 2xx nhưng body không phải JSON đọc được (thường là sai địa
  /// chỉ, proxy trả trang HTML). Không phải lỗi mạng, nhưng cũng không biết
  /// thao tác đã tới backend thật hay chưa.
  bool get isInvalidResponse => errorCode == invalidResponseCode;

  /// Lệnh ghi (không phải GET) nhận 502/503/504 không phải do backend trả:
  /// proxy có thể đã chuyển yêu cầu tới backend và backend đã ghi xong.
  final bool gatewayAfterWrite;

  /// Không biết thao tác đã được ghi hay chưa: nên tải lại trước khi bấm lại.
  bool get outcomeUnknown =>
      isNetwork || isInvalidResponse || gatewayAfterWrite;

  /// Như [outcomeUnknown], chặt hơn, cho màn ghi tiền giữ lệnh và mã yêu cầu:
  /// mất kết nối database đúng lúc COMMIT thì backend trả 500 (hoặc 5xx) dù
  /// khoản có thể đã ghi. 5xx có [errorCode] là backend chủ động từ chối, chắc
  /// chắn chưa ghi. Màn không gửi lại được cùng mã thì dùng [outcomeUnknown].
  bool get moneyOutcomeUnknown =>
      outcomeUnknown || (statusCode! >= 500 && errorCode == null);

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
    this.onServerTime,
  }) : _http = client ?? http.Client();

  final Uri baseUrl;
  final Duration timeout;
  final http.Client _http;

  /// Giờ máy chủ đọc từ header `Date` của phản hồi JSON.
  final void Function(DateTime instant)? onServerTime;

  String? token;

  /// Token đang dùng bị máy chủ từ chối.
  void Function()? onUnauthorized;
  void Function()? onPasswordChangeRequired;

  Future<Object?> get(String path, [Map<String, String>? query]) =>
      _send('GET', path, query: query).then((r) => r.body);

  /// Như [get], kèm việc máy chủ báo danh sách bị cắt (header `X-Truncated`).
  Future<({Object? body, bool truncated})> getList(
    String path, [
    Map<String, String>? query,
  ]) => _send('GET', path, query: query);

  Future<Object?> post(String path, [Map<String, Object?>? body]) =>
      _send('POST', path, body: body).then((r) => r.body);

  Future<Object?> patch(String path, Map<String, Object?> body) =>
      _send('PATCH', path, body: body).then((r) => r.body);

  Future<Object?> put(String path, Map<String, Object?> body) =>
      _send('PUT', path, body: body).then((r) => r.body);

  Future<Object?> delete(String path) =>
      _send('DELETE', path).then((r) => r.body);

  Future<({Object? body, bool truncated})> _send(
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
    // Trang lỗi HTML có thể của Wi-Fi/proxy chen giữa: không tin giờ của nó.
    if (data != null) _reportServerTime(response.headers);
    if (status >= 200 && status < 300) {
      // Gói http đưa tên header về chữ thường.
      return (body: data, truncated: response.headers['x-truncated'] == 'true');
    }

    final fields = data is Map<String, Object?> ? data : const {};
    final errorCode = fields['errorCode'] as String?;
    // 502/503/504 của backend (NestJS) luôn có body JSON mang `statusCode`
    // trùng mã HTTP, và gần như luôn là chưa ghi (trừ mất kết nối database lúc
    // COMMIT, xem [ApiException.moneyOutcomeUnknown]).
    // Không có body đó thì là proxy (lệnh ghi có thể đã chạy xong), hoặc máy chủ
    // đang tắt (chưa chạy): không phân biệt được nên coi là chưa rõ.
    final gatewayAfterWrite =
        method != 'GET' &&
        (status == 502 || status == 503 || status == 504) &&
        fields['statusCode'] != status;
    // Phản hồi muộn của phiên cũ không được đá phiên mới ra.
    if (sentToken != null && sentToken == token) {
      if (status == 401) onUnauthorized?.call();
      if (errorCode == 'password_change_required') {
        onPasswordChangeRequired?.call();
      }
    }
    throw ApiException(
      gatewayAfterWrite
          ? 'Máy chủ không trả kết quả (mã $status).'
          : _messageOf(status, fields['message']),
      statusCode: status,
      errorCode: errorCode,
      gatewayAfterWrite: gatewayAfterWrite,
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
