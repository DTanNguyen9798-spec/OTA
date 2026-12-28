import 'package:material_ui/material_ui.dart';

import 'pop_block.dart';

/// Lời nhắn khi nút "Xem đơn mới" gặp form đang sửa dở.
const unsavedBlockText = 'Đang sửa dở. Lưu hoặc bỏ thay đổi rồi bấm lại';

/// Bọc form trong hộp thoại hoặc màn: đã sửa mà đóng hay quay lại thì hỏi
/// "Bỏ thay đổi?"; chưa sửa thì đóng ngay.
///
/// Chỉ chặn `maybePop` (nút lùi, chạm ra ngoài, Esc), nên nút "Huỷ" của form
/// phải gọi `Navigator.maybePop`; lưu xong vẫn `Navigator.pop` như thường. Việc
/// chặn đóng khi đang gửi do nơi gửi tự giữ.
class DiscardGuard extends StatefulWidget {
  const DiscardGuard({
    super.key,
    required this.isDirty,
    this.listenable,
    required this.child,
  });

  /// Form có khác lúc mở không.
  final bool Function() isDirty;

  /// Đổi mà không dựng lại nơi gọi (ô nhập chữ) thì đưa vào đây.
  final Listenable? listenable;
  final Widget child;

  @override
  State<DiscardGuard> createState() => _DiscardGuardState();
}

class _DiscardGuardState extends State<DiscardGuard> {
  bool _asking = false;

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    final route = ModalRoute.of(context);
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Bỏ thay đổi?'),
        content: const Text('Những gì vừa sửa chưa được lưu.'),
        actions: [
          TextButton(
            key: const ValueKey('discardStay'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Ở lại'),
          ),
          FilledButton(
            key: const ValueKey('discardConfirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Bỏ'),
          ),
        ],
      ),
    );
    _asking = false;
    // Phiên hết hạn có thể đã đóng form trong lúc đang hỏi.
    if (discard == true && mounted && (route?.isCurrent ?? false)) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.listenable ?? const AlwaysStoppedAnimation<int>(0),
    child: widget.child,
    builder: (context, child) {
      final dirty = widget.isDirty();
      setPopBlockReason(context, dirty ? unsavedBlockText : null);
      return PopScope(
        canPop: !dirty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _ask();
        },
        child: child!,
      );
    },
  );
}
