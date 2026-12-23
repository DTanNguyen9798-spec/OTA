import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/session.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.auth});

  final AuthController auth;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _hotel = TextEditingController();
  final _staff = TextEditingController();
  final _password = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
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
