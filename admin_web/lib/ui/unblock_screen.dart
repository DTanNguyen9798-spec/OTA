import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';

/// Cùng dạng mã mà máy chủ nhận (`unblockGuestDeviceSchema`).
final _hotelCodePattern = RegExp(r'^[A-Z][A-Z0-9]{1,15}$');
final _bookingCodePattern = RegExp(r'^[A-HJKMNP-Z2-9]{6}$');

/// Mở chặn máy khách bị chặn giữ chỗ vì không đến. Người quản trị chỉ nhập mã
/// khách sạn và mã đơn; web không nhận, không hiện mã máy hay thông tin khách.
class UnblockScreen extends StatefulWidget {
  const UnblockScreen({super.key, required this.api});

  final AdminApi api;

  @override
  State<UnblockScreen> createState() => _UnblockScreenState();
}

class _UnblockScreenState extends State<UnblockScreen> {
  final _hotelCode = TextEditingController();
  final _bookingCode = TextEditingController();

  /// Đang hỏi xác nhận hoặc đang gửi: khoá ô và nút để không gửi hai lần.
  bool _busy = false;
  String? _error;
  String? _result;

  @override
  void dispose() {
    _hotelCode.dispose();
    _bookingCode.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final hotelCode = _hotelCode.text.trim().toUpperCase();
    final bookingCode = _bookingCode.text.trim().toUpperCase();
    final invalid = !_hotelCodePattern.hasMatch(hotelCode)
        ? 'Mã khách sạn gồm 2 đến 16 chữ cái hoặc số, bắt đầu bằng chữ.'
        : !_bookingCodePattern.hasMatch(bookingCode)
        ? 'Mã đơn gồm 6 chữ cái hoặc số (không có I, L, O, 0, 1).'
        : null;
    setState(() {
      _error = invalid;
      _result = null;
    });
    if (invalid != null) return;

    setState(() => _busy = true);
    try {
      if (!await _confirm(hotelCode, bookingCode) || !mounted) return;
      final noShows = await widget.api.unblockGuestDevice(
        hotelCode: hotelCode,
        bookingCode: bookingCode,
      );
      if (!mounted) return;
      final booking = 'đơn $bookingCode (khách sạn $hotelCode)';
      setState(
        () => _result = noShows == 0
            ? 'Máy đã đặt $booking không còn lượt không đến nào đang bị tính, '
                  'nên không có gì để xoá.'
            : 'Đã xoá $noShows lượt không đến của máy đã đặt $booking.',
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(
        () => _error = switch (error.errorCode) {
          'booking_not_found' =>
            'Không tìm thấy đơn này. Kiểm tra lại mã khách sạn và mã đơn.',
          'not_guest_app_booking' =>
            'Đơn này không đặt từ app Khách nên không mở chặn được. '
                'Hãy dùng mã một đơn khách đã đặt qua app.',
          _ when error.outcomeUnknown =>
            '${error.message}\nChưa rõ đã mở chặn chưa. Bấm Mở chặn lần nữa '
                'cũng không sao.',
          _ => error.message,
        },
      );
    } catch (error, stack) {
      // Vd. phản hồi sai kiểu: vẫn báo lỗi ra màn hình.
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (mounted) {
        setState(
          () => _error =
              'Có lỗi không mong đợi, chưa rõ đã mở chặn chưa.\n'
              'Bấm Mở chặn lần nữa cũng không sao.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String hotelCode, String bookingCode) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mở chặn máy này?'),
        content: Text(
          'Các lượt không đến của máy đã đặt đơn $bookingCode (khách sạn '
          '$hotelCode), tính ở mọi khách sạn, sẽ được xoá. '
          'Trạng thái đơn, tiền và báo cáo không đổi. '
          'Nếu sau này máy đó lại không đến thì vẫn bị tính và có thể bị chặn lại.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            key: const ValueKey('confirmUnblock'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Mở chặn'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Mở chặn máy đặt ảo', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 8),
        const Text(
          'Khách đặt nhiều lần mà không đến thì máy của họ bị chặn giữ chỗ. '
          'Để mở lại, nhập mã khách sạn và mã một đơn khách đã đặt qua app.',
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: 380,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('unblockHotelCode'),
                  controller: _hotelCode,
                  enabled: !_busy,
                  maxLength: 16,
                  inputFormatters: [
                    FilteringTextInputFormatter.deny(RegExp(r'\s')),
                  ],
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Mã khách sạn'),
                ),
                TextField(
                  key: const ValueKey('unblockBookingCode'),
                  controller: _bookingCode,
                  enabled: !_busy,
                  maxLength: 6,
                  inputFormatters: [
                    FilteringTextInputFormatter.deny(RegExp(r'\s')),
                  ],
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Mã đơn'),
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  key: const ValueKey('unblock'),
                  onPressed: _busy ? null : _submit,
                  child: const Text('Mở chặn'),
                ),
              ],
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(
            _error!,
            key: const ValueKey('unblockError'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ],
        if (_result != null) ...[
          const SizedBox(height: 12),
          Text(_result!, key: const ValueKey('unblockResult')),
        ],
      ],
    );
  }
}
