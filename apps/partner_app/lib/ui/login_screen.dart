import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../alarm/alarm.dart';
import '../data/api_client.dart';
import '../data/session.dart';

/// Nhịp chuông khi phiên tự hết, bằng nhịp chuông đơn mới.
const _ringEvery = Duration(seconds: 3);

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.auth, this.ring = playAlarm});

  final AuthController auth;

  /// Reo lặp khi phiên tự hết giữa ca, tới khi có người chạm hoặc đăng nhập.
  final void Function() ring;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _hotel = TextEditingController();
  final _staff = TextEditingController();
  final _password = TextEditingController();
  bool _sending = false;
  String? _error;
  Timer? _ringer;

  @override
  void initState() {
    super.initState();
    if (!widget.auth.expiredOnDuty) return;
    widget.ring();
    _ringer = Timer.periodic(_ringEvery, (_) => widget.ring());
    // Nghe toàn app: hộp báo lỗi của thao tác dở có thể đang đè lên màn này.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) _ringer?.cancel();
  }

  bool _onKey(KeyEvent event) {
    _ringer?.cancel();
    return false;
  }

  @override
  void dispose() {
    if (_ringer != null) {
      _ringer!.cancel();
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
      HardwareKeyboard.instance.removeHandler(_onKey);
    }
    _hotel.dispose();
    _staff.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_sending) return;
    if (_hotel.text.trim().isEmpty ||
        _staff.text.trim().isEmpty ||
        _password.text.isEmpty) {
      setState(() => _error = 'Nhập đủ ba ô.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    String? error;
    try {
      await widget.auth.login(
        hotelCode: _hotel.text,
        staffCode: _staff.text,
        password: _password.text,
      );
    } on ApiException catch (e) {
      error = e.message;
    } catch (_) {
      // Lỗi lạ cũng phải mở lại nút, không để kẹt.
      error = 'Có lỗi không mong đợi, thử lại sau.';
    }
    if (mounted) {
      setState(() {
        _sending = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = _error ?? widget.auth.notice;
    return FormPage(
      title: 'Đăng nhập lễ tân',
      children: [
        // Chạm chỉ tắt chuông, dòng này còn tới khi đăng nhập xong.
        if (widget.auth.expiredOnDuty) const _NotSignedInWarning(),
        TextField(
          key: const ValueKey('hotel-code'),
          controller: _hotel,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Mã khách sạn'),
        ),
        TextField(
          key: const ValueKey('staff-code'),
          controller: _staff,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Mã nhân viên'),
        ),
        TextField(
          key: const ValueKey('password'),
          controller: _password,
          obscureText: true,
          onSubmitted: (_) => _submit(),
          decoration: const InputDecoration(labelText: 'Mật khẩu'),
        ),
        if (message != null) ErrorText(message),
        FilledButton(
          key: const ValueKey('login'),
          onPressed: _sending ? null : _submit,
          child: Text(_sending ? 'Đang đăng nhập…' : 'Đăng nhập'),
        ),
      ],
    );
  }
}

class _NotSignedInWarning extends StatelessWidget {
  const _NotSignedInWarning();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        key: const ValueKey('notSignedIn'),
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            spacing: 12,
            children: [
              Icon(Icons.notifications_off, color: scheme.onErrorContainer),
              Expanded(
                child: Text(
                  'Chưa đăng nhập, đơn mới sẽ không kêu',
                  style: Theme.of(context).textTheme.titleMedium!
                      .copyWith(color: scheme.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Khung chung của các màn trước khi vào quầy.
class FormPage extends StatelessWidget {
  const FormPage({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Text(title, style: Theme.of(context).textTheme.headlineSmall),
                ...children,
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class ErrorText extends StatelessWidget {
  const ErrorText(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Text(
    message,
    style: TextStyle(color: Theme.of(context).colorScheme.error),
  );
}

/// Nhịp tự thử lại khi chưa tới được máy chủ.
const retryEvery = Duration(seconds: 15);

/// Còn phiên đã lưu nhưng chưa tới được máy chủ: thử lại, khỏi gõ lại mật khẩu.
/// Tự thử theo nhịp và khi mở lại app, để quầy không đứng mãi mà không có chuông.
class UnreachableScreen extends StatefulWidget {
  const UnreachableScreen({super.key, required this.auth});

  final AuthController auth;

  @override
  State<UnreachableScreen> createState() => _UnreachableScreenState();
}

class _UnreachableScreenState extends State<UnreachableScreen> {
  late final Timer _timer;
  late final AppLifecycleListener _lifecycle;

  AuthController get auth => widget.auth;

  void _retry() => unawaited(auth.restore(quiet: true));

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(retryEvery, (_) => _retry());
    _lifecycle = AppLifecycleListener(onResume: _retry);
  }

  @override
  void dispose() {
    _timer.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormPage(
    title: 'Chưa vào được',
    children: [
      if (auth.notice != null) ErrorText(auth.notice!),
      FilledButton(onPressed: auth.restore, child: const Text('Thử lại')),
      TextButton(onPressed: auth.logout, child: const Text('Đăng xuất')),
    ],
  );
}
