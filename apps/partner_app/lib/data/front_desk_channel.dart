import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/web_socket_channel.dart';

/// Một kết nối tới kênh báo đơn. Tách riêng để test không cần mạng.
abstract interface class FrontDeskLink {
  /// Kết thúc (done) khi kết nối đóng hoặc không mở được.
  Stream<Object?> get messages;
  int? get closeCode;
  String? get closeReason;
  void send(String text);
  void close();
}

class WebSocketLink implements FrontDeskLink {
  WebSocketLink(Uri url) : _channel = WebSocketChannel.connect(url) {
    // Lỗi mở kết nối cũng tới qua `messages`.
    _channel.ready.ignore();
  }

  final WebSocketChannel _channel;

  @override
  Stream<Object?> get messages => _channel.stream;

  @override
  int? get closeCode => _channel.closeCode;

  @override
  String? get closeReason => _channel.closeReason;

  @override
  void send(String text) => _channel.sink.add(text);

  @override
  void close() => _channel.sink.close().ignore();
}

/// Đơn xác nhận đã lâu hơn mức này (outbox gửi bù) thì chỉ cập nhật, không reo.
const freshOrderAge = Duration(minutes: 2);

const _closeUnauthenticated = 4401;
const _closeForbidden = 4403;
const _connectTimeout = Duration(seconds: 10);
const _maxRetryDelay = Duration(seconds: 30);
const _rememberedEvents = 500;

/// Kênh báo đơn `/front-desk` (docs/nghiep-vu-khach-san.md, mục 8).
///
/// Chỉ là tiếng gõ cửa: dữ liệu vẫn đọc qua REST, và app vẫn tự tải lại định
/// kỳ phòng khi kênh đứt. Không ghi log: tin đăng nhập chứa token.
class FrontDeskChannel {
  FrontDeskChannel({
    required this.url,
    required this.token,
    required this.onNewOrder,
    required this.onChange,
    required this.onSessionEnded,
    this.connect = WebSocketLink.new,
  });

  final Uri url;
  final String? Function() token;

  /// Đơn vừa được xác nhận.
  final void Function(String bookingId) onNewOrder;

  /// Danh sách có thể đã đổi.
  final void Function() onChange;

  /// Máy chủ không còn nhận phiên này.
  final void Function() onSessionEnded;
  final FrontDeskLink Function(Uri url) connect;

  FrontDeskLink? _link;
  StreamSubscription<Object?>? _subscription;
  Timer? _watchdog;
  Timer? _retry;
  Duration _silenceLimit = _connectTimeout;
  int _failures = 0;
  bool _stopped = false;

  /// Máy chủ gửi lại khi chưa chắc đã tới, nên bỏ tin trùng theo `eventId`.
  final Set<String> _seen = {};

  void start() => _open();

  void dispose() {
    _stopped = true;
    _retry?.cancel();
    _drop();
  }

  void _open() {
    final token = this.token();
    if (_stopped || token == null) return;
    final link = connect(url);
    _link = link;
    _subscription = link.messages.listen(
      _receive,
      // `onDone` tới ngay sau, xử lý ở đó.
      onError: (Object _) {},
      onDone: () => _closed(link),
    );
    _silenceLimit = _connectTimeout;
    _watch();
    link.send(
      jsonEncode({
        'event': 'auth',
        'data': {'token': token},
      }),
    );
  }

  void _drop() {
    _watchdog?.cancel();
    _subscription?.cancel();
    _subscription = null;
    _link?.close();
    _link = null;
  }

  void _reconnect() {
    _drop();
    if (_stopped) return;
    final delay = Duration(seconds: 1 << min(_failures++, 5));
    _retry = Timer(delay < _maxRetryDelay ? delay : _maxRetryDelay, _open);
  }

  /// Mạng rớt có khi không báo đóng, nên im lặng quá lâu thì tự nối lại.
  void _watch() {
    _watchdog?.cancel();
    _watchdog = Timer(_silenceLimit, _reconnect);
  }

  void _closed(FrontDeskLink link) {
    switch (link.closeCode) {
      // Đăng nhập chậm vì mạng yếu thì thử lại, không đá lễ tân ra.
      case _closeUnauthenticated when link.closeReason != 'auth_timeout':
        dispose();
        onSessionEnded();
      case _closeForbidden:
        dispose();
        // Lần tải này cho biết vì sao (đổi mật khẩu tạm, mất quyền).
        onChange();
      default:
        _reconnect();
    }
  }

  void _receive(Object? message) {
    if (message is! String) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(message);
    } on FormatException {
      return;
    }
    if (decoded case {
      'event': final String event,
      'data': final Map<String, Object?> data,
    }) {
      _handle(event, data);
    }
  }

  void _handle(String event, Map<String, Object?> data) {
    if (event == 'ready') {
      _failures = 0;
      final beat = data['heartbeatSeconds'];
      // Cho lỡ một nhịp, cộng vài giây mạng chậm.
      _silenceLimit = Duration(seconds: (beat is int ? beat : 25) * 2 + 5);
      _watch();
      // Tin gửi lúc mất kết nối không được gửi lại.
      return onChange();
    }
    _watch();
    if (!event.startsWith('booking.')) return;
    final eventId = data['eventId'];
    if (eventId is String) {
      if (!_seen.add(eventId)) return;
      if (_seen.length > _rememberedEvents) _seen.remove(_seen.first);
    }
    final bookingId = data['bookingId'];
    final age = data['ageSeconds'];
    if (event == 'booking.confirmed' &&
        bookingId is String &&
        age is int &&
        age <= freshOrderAge.inSeconds) {
      onNewOrder(bookingId);
    } else {
      onChange();
    }
  }
}
