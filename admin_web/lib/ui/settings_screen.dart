import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

import 'common.dart';

/// Cài đặt toàn hệ thống. Hiện có nút ẩn danh của app Khách
/// (`platform_settings.guest_app_anonymous`).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.api});

  final AdminApi api;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool? _anonymous;
  bool _busy = false;
  bool _confirming = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final value = await widget.api.guestAppAnonymous();
      if (mounted) setState(() => _anonymous = value);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error, stack) {
      // Vd. phản hồi sai kiểu: vẫn báo lỗi ra màn hình.
      _report(error, stack);
      if (mounted) {
        setState(() => _error = 'Có lỗi không mong đợi.\nHãy tải lại cài đặt.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _report(Object error, StackTrace stack) {
    FlutterError.reportError(
      FlutterErrorDetails(exception: error, stack: stack),
    );
  }

  /// Tắt ẩn danh là mở thông tin khách cho khách sạn nên hỏi lại trước.
  Future<void> _set(bool anonymous) async {
    if (_busy || _confirming) return;
    if (!anonymous) {
      _confirming = true;
      final ok = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Tắt ẩn danh?'),
          content: const Text(
            'Đơn đặt qua app Khách sẽ hiện họ tên khách cho những khách sạn '
            'cũng đã tắt ẩn danh ở trang quản trị của mình.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Huỷ'),
            ),
            FilledButton(
              key: const ValueKey('confirmDisable'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Tắt ẩn danh'),
            ),
          ],
        ),
      );
      _confirming = false;
      if (ok != true || !mounted) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final value = await widget.api.setGuestAppAnonymous(anonymous);
      if (mounted) setState(() => _anonymous = value);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
      // Không biết máy chủ đã ghi chưa: đọc lại để công tắc đúng sự thật.
      if (error.outcomeUnknown) {
        try {
          final value = await widget.api.guestAppAnonymous();
          if (!mounted) return;
          setState(() {
            if (value == anonymous) {
              _anonymous = value;
              _error = 'Kết nối trục trặc nhưng cài đặt đã được lưu.';
            } else {
              // Vẫn là giá trị cũ: lệnh ghi có thể còn đang chạy ở máy chủ. Hiện công
              // tắc lúc này có thể sai ngay sau đó, nên để người dùng bấm Thử lại.
              _anonymous = null;
              _error =
                  '${error.message}\nChưa rõ đã lưu chưa. '
                  'Bấm Thử lại để xem trạng thái thật.';
            }
          });
        } catch (readError, stack) {
          if (readError is! ApiException) _report(readError, stack);
          // Không đọc lại được: ẩn công tắc, để hiện nút Thử lại.
          if (mounted) {
            setState(() {
              _anonymous = null;
              _error =
                  '${error.message}\nChưa rõ đã lưu chưa. '
                  'Bấm Thử lại để xem trạng thái thật.';
            });
          }
        }
      }
    } catch (error, stack) {
      _report(error, stack);
      // Không biết máy chủ đã ghi chưa: không hiện công tắc có thể sai,
      // để người dùng bấm Thử lại đọc trạng thái thật.
      if (mounted) {
        setState(() {
          _anonymous = null;
          _error =
              'Có lỗi không mong đợi, chưa rõ đã lưu chưa.\n'
              'Bấm Thử lại để tải lại cài đặt.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final anonymous = _anonymous;
    return ListView(
      padding: pagePadding(context),
      children: [
        const PageHeader('Cài đặt'),
        const SizedBox(height: 16),
        if (anonymous == null && _busy)
          const Center(child: CircularProgressIndicator())
        else if (anonymous == null)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Chưa tải được cài đặt.'),
              TextButton(onPressed: _load, child: const Text('Thử lại')),
            ],
          )
        else
          Card(
            child: SwitchListTile(
              key: const ValueKey('guestAppAnonymous'),
              title: const Text('Ẩn danh thông tin khách trong app Khách'),
              subtitle: Text(
                anonymous
                    ? 'Đang bật: đơn từ app Khách chỉ hiện mã đơn, mã check-in, '
                          'biệt danh cho mọi khách sạn.'
                    : 'Đang tắt: khách sạn nào cũng tắt ẩn danh thì thấy họ '
                          'tên khách của đơn app Khách.',
              ),
              value: anonymous,
              onChanged: _busy ? null : _set,
            ),
          ),
        if (_error != null) ...[
          const SizedBox(height: 4),
          // Nút "Thử lại" đã nằm ở trên khi chưa tải được.
          ErrorNotice(_error!, textKey: const ValueKey('settingsError')),
        ],
      ],
    );
  }
}
