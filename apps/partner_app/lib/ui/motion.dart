import 'package:material_ui/material_ui.dart';

/// Đổi trạng thái (mục 4 docs/thiet-ke-giao-dien.md): 150–200 ms.
const stateChangeDuration = Duration(milliseconds: 180);

/// Hiện dần [child] khi [value] đổi. Chỉ động độ mờ và không dựng lại [child],
/// nên chữ đang gõ và chỗ đang cuộn giữ nguyên. Bật "giảm chuyển động" thì đổi
/// ngay.
class FadeOnChange extends StatefulWidget {
  const FadeOnChange({super.key, required this.value, required this.child});

  final Object value;
  final Widget child;

  @override
  State<FadeOnChange> createState() => _FadeOnChangeState();
}

class _FadeOnChangeState extends State<FadeOnChange>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: stateChangeDuration,
    value: 1,
  );

  /// Không bắt đầu từ 0: nội dung không chớp trắng.
  late final _opacity = _controller.drive(
    Tween<double>(
      begin: 0.4,
      end: 1,
    ).chain(CurveTween(curve: Curves.easeOutCubic)),
  );

  @override
  void didUpdateWidget(FadeOnChange old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}
