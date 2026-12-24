import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/api_client.dart';

/// Phần nói chuyện với Firebase, tách ra để test thay bằng bản giả.
abstract interface class PushPlatform {
  /// `false` khi máy chưa có cấu hình Firebase (thiếu google-services.json):
  /// mọi phần còn lại bỏ qua, app chạy như chưa có thông báo đẩy.
  Future<bool> init();

  /// Android 13+ và iOS hỏi người dùng. `false` khi bị từ chối.
  Future<bool> requestPermission();

  /// Đã được phép chưa, không bật hộp hỏi.
  Future<bool> hasPermission();
  Future<String?> getToken();
  Stream<String> get onTokenRefresh;

  /// App vừa được mở từ trạng thái tắt hẳn bằng cách bấm thông báo.
  Future<bool> openedFromNotification();

  /// Lễ tân bấm thông báo khi app đang chạy nền.
  Stream<void> get onNotificationOpened;

  /// Tin tới khi app đang mở.
  Stream<void> get onForegroundMessage;
}

/// Vì sao máy không nhận được thông báo đẩy.
enum PushProblem {
  /// Người dùng chưa cho phép, hoặc đã tắt, thông báo.
  denied,

  /// Chưa lấy được mã FCM hoặc chưa báo được cho máy chủ; app tự thử lại.
  failed,
}

/// Đăng ký máy nhận thông báo đơn mới, và báo cho giao diện khi lễ tân bấm
/// vào thông báo. Lỗi gì cũng nuốt: thiếu thông báo đẩy thì quầy vẫn có
/// WebSocket và SMS dự phòng, không được làm hỏng đăng nhập hay đăng xuất.
class PushService extends ChangeNotifier {
  PushService({required this.api, this.platform, required this.platformName});

  final ApiClient api;

  /// `null` (bản web, test) thì tắt hẳn.
  final PushPlatform? platform;

  /// `android` hoặc `ios`, gửi kèm token.
  final String platformName;

  bool? _ready;
  Future<bool>? _initializing;
  String? _registered;

  /// Token đăng nhập lúc đăng ký được: đổi phiên thì phải đăng ký lại.
  String? _registeredFor;
  Future<void>? _registering;
  String? _registeringFor;

  /// Đã bật hộp xin quyền một lần trong lần chạy app này.
  bool _asked = false;
  bool _wantsBookings = false;
  final _subscriptions = <StreamSubscription<void>>[];
  StreamSubscription<String>? _refresh;
  Future<void>? _sending;
  int _turn = 0;

  /// Đã đăng ký được với máy chủ chưa (để test và hiển thị).
  bool get registered =>
      _registered != null && api.token != null && _registeredFor == api.token;

  PushProblem? _problem;

  /// `null` khi đang nhận được, chưa thử xong lần nào, bản web hoặc chưa cấu hình
  /// Firebase. Không báo thay đổi: màn chính tự vẽ lại mỗi giây.
  PushProblem? get problem => _problem;

  /// Mở lại app: người dùng có thể vừa tắt thông báo trong cài đặt máy. Vừa bật
  /// lại thì [register] lo.
  Future<void> checkPermission() async {
    if (!_asked || !registered) return;
    try {
      if (!await platform!.hasPermission()) {
        _problem = PushProblem.denied;
      } else if (_problem == PushProblem.denied) {
        _problem = null;
      }
    } catch (_) {}
  }

  /// Có thông báo vừa được bấm, giao diện nên mở tab đơn. Đọc bằng
  /// [takeOpenBookings] để chỉ mở một lần.
  bool get wantsBookings => _wantsBookings;

  bool takeOpenBookings() {
    final wants = _wantsBookings;
    _wantsBookings = false;
    return wants;
  }

  /// Gọi sớm lúc mở app: bắt kịp thông báo đã mở app từ trạng thái tắt.
  /// [onMessage] chạy khi có tin lúc app đang mở (để tải lại danh sách).
  Future<void> init({void Function()? onMessage}) async {
    if (!await _ensureReady()) return;
    final p = platform!;
    _subscriptions
      ..add(p.onNotificationOpened.listen((_) => _openBookings()))
      ..add(p.onForegroundMessage.listen((_) => onMessage?.call()));
    try {
      if (await p.openedFromNotification()) _openBookings();
    } catch (_) {}
  }

  /// Sau khi đăng nhập (đã đổi mật khẩu tạm), và gọi lại khi chưa [registered].
  /// Gọi lại nhiều lần vẫn đúng: đang chạy thì dùng lại, hộp xin quyền chỉ bật
  /// một lần.
  Future<void> register() {
    final running = _registering;
    if (running != null && _registeringFor == api.token) return running;
    _registeringFor = api.token;
    late final Future<void> next;
    next = _register().whenComplete(() {
      if (identical(_registering, next)) _registering = null;
    });
    return _registering = next;
  }

  Future<void> _register() async {
    if (!await _ensureReady()) return;
    final p = platform!;
    final session = api.token;
    try {
      final bool allowed;
      if (_asked) {
        allowed = await p.hasPermission();
      } else {
        allowed = await p.requestPermission();
        _asked = true;
      }
      if (!allowed) {
        _problem = PushProblem.denied;
        return;
      }
      // FCM đổi token (cài lại, xoá dữ liệu): báo lại máy chủ khi còn đăng nhập.
      // Gắn trước lần gửi đầu để lần gửi đó hỏng cũng không lỡ token mới.
      _refresh ??= p.onTokenRefresh.listen((token) {
        if (api.token == null) return;
        // Gửi hỏng thì [registered] là false để nhịp sau đăng ký lại.
        // Giữ [_registered] để đăng xuất vẫn gỡ token cũ trên máy chủ.
        _registeredFor = null;
        _send(token).catchError((Object _) {
          if (!registered) _problem = PushProblem.failed;
        });
      });
      // Treo thì coi như hỏng, không thì các lần thử sau cứ chờ lần này.
      final token = await p.getToken().timeout(const Duration(seconds: 30));
      if (token == null || token.isEmpty) {
        _problem = PushProblem.failed;
        return;
      }
      await _send(token);
    } catch (_) {
      // Lần mở lại app hay nhịp sau thử lại. Lỗi của phiên cũ thì bỏ qua.
      if (api.token == session && !registered) _problem = PushProblem.failed;
    }
  }

  /// Trước khi đăng xuất, lúc token đăng nhập còn dùng được.
  Future<void> unregister() async {
    if (_registered == null || api.token == null) return;
    _registered = null;
    try {
      await api.delete('device-tokens/current');
    } catch (_) {
      // Máy chủ tự dọn khi phiên bị thu hồi.
    }
  }

  /// Gửi lần lượt, để máy chủ không nhận token cũ sau token mới. Chỉ lượt mới
  /// nhất được coi là đã đăng ký: lượt cũ xong muộn không che lượt mới bị hỏng.
  Future<void> _send(String token) {
    final session = api.token;
    final turn = ++_turn;
    Future<void> put() async {
      // Đã đăng xuất hoặc đổi phiên trong lúc chờ.
      if (api.token != session) return;
      await api.put('device-tokens/current', {
        'token': token,
        'platform': platformName,
      });
      _registered = token;
      if (turn == _turn) {
        _registeredFor = session;
        _problem = null;
      }
    }

    final previous = _sending;
    final next = previous == null ? put() : previous.then((_) => put());
    _sending = next.catchError((Object _) {});
    return next;
  }

  void _openBookings() {
    _wantsBookings = true;
    notifyListeners();
  }

  Future<bool> _ensureReady() async {
    if (_ready != null) return _ready!;
    final p = platform;
    if (p == null) return _ready = false;
    _initializing ??= () async {
      try {
        return await p.init();
      } catch (_) {
        return false;
      }
    }();
    return _ready = await _initializing!;
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    unawaited(_refresh?.cancel());
    super.dispose();
  }
}
