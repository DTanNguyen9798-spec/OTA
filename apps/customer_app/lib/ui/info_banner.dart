import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../domain/stay_window.dart';
import 'motion.dart';
import 'theme.dart';

/// Chỉ những điều app đang làm thật; không khuyến mãi, không lời hứa thêm.
final _facts = <({IconData icon, String title, String body})>[
  (
    icon: Icons.person_off_outlined,
    title: 'Không cần tài khoản',
    body: 'Bạn đặt phòng bằng biệt danh.',
  ),
  (
    icon: Icons.timer_outlined,
    title: 'Giữ chỗ trong ${holdDuration.inMinutes} phút',
    body: 'Đủ để bạn xem lại rồi xác nhận.',
  ),
  (
    icon: Icons.payments_outlined,
    title: 'Chưa thu tiền khi đặt',
    body: 'Bạn không cần nhập thẻ để giữ phòng.',
  ),
];

/// Băng thẻ thông tin: 5 giây sang thẻ kế, đủ hai vòng thì dừng ở thẻ đầu. Đang chạm
/// hoặc bật giảm chuyển động thì không tự trượt; vuốt để xem tay.
class InfoBanner extends StatefulWidget {
  const InfoBanner({super.key});

  static const interval = Duration(seconds: 5);

  @override
  State<InfoBanner> createState() => _InfoBannerState();
}

class _InfoBannerState extends State<InfoBanner> {
  int _index = 0;

  /// Hướng trượt vào: 1 từ phải, -1 từ trái.
  int _direction = 1;
  int _left = 0;
  bool _active = false;
  bool _touching = false;

  /// Quãng vuốt ngang của lần chạm này, dương là sang phải.
  double _dragged = 0;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = motionActive(context);
    if (active == _active) return;
    _active = active;
    // Màn hiện lại thì chạy lại từ đầu số lượt.
    _left = _facts.length * 2;
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_active || _touching || _left <= 0) return;
    _timer = Timer(InfoBanner.interval, () {
      _left--;
      _show(1);
      _schedule();
    });
  }

  void _show(int step) {
    setState(() {
      _direction = step;
      _index = (_index + step) % _facts.length;
    });
  }

  void _touch(bool down) {
    // Băng bị gỡ khi ngón tay còn giữ thì vẫn nhận lúc nhấc tay.
    if (!mounted) return;
    _touching = down;
    _schedule();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Listener(
      onPointerDown: (_) => _touch(true),
      onPointerUp: (_) => _touch(false),
      onPointerCancel: (_) => _touch(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => _dragged = 0,
        onHorizontalDragUpdate: (d) => _dragged += d.primaryDelta ?? 0,
        onHorizontalDragEnd: (d) {
          // Trình đọc màn hình cuộn ngang thì vận tốc luôn bằng 0, chỉ có quãng vuốt.
          final v = d.primaryVelocity ?? 0;
          final move = v != 0 ? v : (_dragged.abs() >= 40 ? _dragged : 0);
          if (move != 0) _show(move < 0 ? 1 : -1);
        },
        child: ShineBadge(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: c.secondaryContainer,
              borderRadius: BorderRadius.circular(Radii.card),
            ),
            child: Padding(
              padding: const EdgeInsets.all(Space.m),
              child: Column(
                children: [
                  // Mọi thẻ đều giữ chỗ nên băng cao bằng thẻ dài nhất, không nhảy.
                  Stack(
                    children: [
                      for (var i = 0; i < _facts.length; i++)
                        Visibility(
                          visible: i == _index,
                          maintainSize: true,
                          maintainState: true,
                          maintainAnimation: true,
                          child: _Fact(
                            key: ValueKey(i),
                            fact: _facts[i],
                            current: i == _index,
                            direction: _direction,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: Space.s),
                  ExcludeSemantics(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < _facts.length; i++)
                          Container(
                            width: 6,
                            height: 6,
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: c.onSecondaryContainer.withValues(
                                alpha: i == _index ? 1 : 0.3,
                              ),
                            ),
                          ),
                      ],
                    ),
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

class _Fact extends StatefulWidget {
  const _Fact({
    super.key,
    required this.fact,
    required this.current,
    required this.direction,
  });

  final ({IconData icon, String title, String body}) fact;
  final bool current;
  final int direction;

  @override
  State<_Fact> createState() => _FactState();
}

class _FactState extends State<_Fact> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Motion.page,
    value: 1,
  );

  @override
  void didUpdateWidget(_Fact old) {
    super.didUpdateWidget(old);
    if (widget.current && !old.current && !reduceMotion(context)) {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = _c.drive(CurveTween(curve: Motion.enter));
    return FadeTransition(
      opacity: t,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: Offset(0.15 * widget.direction, 0),
          end: Offset.zero,
        ).animate(t),
        child: Row(
          children: [
            Icon(widget.fact.icon, color: c.onSecondaryContainer),
            const SizedBox(width: Space.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.fact.title,
                    style: TextStyle(
                      color: c.onSecondaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    widget.fact.body,
                    style: TextStyle(
                      color: c.onSecondaryContainer,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
