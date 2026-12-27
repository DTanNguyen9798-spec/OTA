import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/session.dart';
import 'login_screen.dart';

/// Mật khẩu tạm do chủ cấp: phải đổi mới dùng tiếp được.
class PasswordScreen extends StatefulWidget {
  const PasswordScreen({super.key, required this.auth});

  final AuthController auth;

  @override
  State<PasswordScreen> createState() => _PasswordScreenState();
}

class _PasswordScreenState extends State<PasswordScreen> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _repeat = TextEditingController();
  bool _sending = false;
  String? _error;

  /// Một lần gửi trước không rõ kết quả: mật khẩu có thể đã đổi.
  bool _maybeChanged = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_sending) return;
    final problem = _next.text.length < 8
        ? 'Mật khẩu mới phải có ít nhất 8 ký tự.'
        : _next.text != _repeat.text
        ? 'Hai lần nhập mật khẩu mới không giống nhau.'
        : null;
    setState(() {
      _error = problem;
      _sending = problem == null;
    });
    if (problem != null) return;
    String? error;
    try {
      await widget.auth.changePassword(
        current: _current.text,
        next: _next.text,
      );
    } on ApiException catch (e) {
      error = e.message;
      // Lần trước có thể đã đổi xong, nên "sai mật khẩu hiện tại" lúc này
      // không có nghĩa là nhập sai.
      if (_maybeChanged && !e.outcomeUnknown) {
        error = '$error\n$passwordMaybeChangedNotice';
      }
      if (e.outcomeUnknown) _maybeChanged = true;
    }
    if (mounted) {
      setState(() {
        _sending = false;
        _error = error;
      });
    }
  }

  Widget _field(
    String key,
    String label,
    TextEditingController controller, {
    bool last = false,
  }) => TextField(
    key: ValueKey(key),
    controller: controller,
    obscureText: true,
    textInputAction: last ? TextInputAction.done : TextInputAction.next,
    onSubmitted: last ? (_) => _submit() : null,
    decoration: InputDecoration(labelText: label),
  );

  @override
  Widget build(BuildContext context) => FormPage(
    title: 'Đổi mật khẩu tạm',
    children: [
      _field('current-password', 'Mật khẩu đang dùng', _current),
      _field('new-password', 'Mật khẩu mới (ít nhất 8 ký tự)', _next),
      _field('repeat-password', 'Nhập lại mật khẩu mới', _repeat, last: true),
      if (_error != null) ErrorText(_error!),
      FilledButton(
        key: const ValueKey('change-password'),
        onPressed: _sending ? null : _submit,
        child: const Text('Đổi mật khẩu'),
      ),
      TextButton(onPressed: widget.auth.logout, child: const Text('Đăng xuất')),
    ],
  );
}
