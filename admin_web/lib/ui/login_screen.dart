import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/session.dart';

/// Dán token quản trị hệ thống. Token chỉ in ra một lần trên máy chủ bằng
/// `npm run platform:admin grant <mã> "<tên>"`, dùng được 12 giờ.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.auth});

  final AuthController auth;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _token = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.auth.login(_token.text);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Có lỗi không mong đợi, thử lại sau.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final notice = _error ?? widget.auth.notice;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Quản trị hệ thống',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Dán token in ra từ lệnh trên máy chủ:\n'
                    'npm run platform:admin grant <mã> "<tên>"',
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const ValueKey('token'),
                    controller: _token,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'Token (pa_...)',
                    ),
                    onSubmitted: (_) => _submit(),
                  ),
                  if (notice != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      notice,
                      key: const ValueKey('loginError'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy && MediaQuery.disableAnimationsOf(context)
                        ? const Text('Đang đăng nhập…')
                        : _busy
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Đăng nhập'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Có phiên đã lưu nhưng chưa hỏi được máy chủ.
class UnreachableScreen extends StatefulWidget {
  const UnreachableScreen({super.key, required this.auth});

  final AuthController auth;

  @override
  State<UnreachableScreen> createState() => _UnreachableScreenState();
}

class _UnreachableScreenState extends State<UnreachableScreen> {
  /// Đang đăng xuất (chờ máy chủ): khoá nút để không gửi hai lần.
  bool _loggingOut = false;

  Future<void> _logout() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      await widget.auth.logout();
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.auth.notice ?? 'Không kết nối được máy chủ.'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _loggingOut ? null : widget.auth.restore,
              child: const Text('Thử lại'),
            ),
            TextButton(
              onPressed: _loggingOut ? null : _logout,
              child: const Text('Đăng xuất'),
            ),
          ],
        ),
      ),
    ),
  );
}
