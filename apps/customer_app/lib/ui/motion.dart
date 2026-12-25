import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'room_photo.dart';
import 'theme.dart';

/// Nhịp khoảng cách dùng chung cho mọi màn.
abstract final class Space {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 20;
  static const double xxl = 28;
}

/// Thời lượng và đường cong (docs/thiet-ke-giao-dien.md mục 4).
/// Lúc ra luôn nhanh hơn lúc vào.
abstract final class Motion {
  static const press = Duration(milliseconds: 110);
  static const state = Duration(milliseconds: 180);
  static const page = Duration(milliseconds: 260);
  static const pageExit = Duration(milliseconds: 220);
  static const Curve enter = Curves.easeOutCubic;

  /// Dùng làm reverseCurve: chạy ngược nên là easeIn.
  static const Curve exit = Curves.easeInCubic;
}

/// Người dùng tắt hiệu ứng (prefers-reduced-motion): mọi chuyển động bỏ hoặc đứng yên.
bool reduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Thời lượng hiệu ứng, bằng 0 khi người dùng tắt hiệu ứng.
Duration motionDuration(BuildContext context, Duration d) =>
    reduceMotion(context) ? Duration.zero : d;

/// Chuyển màn: mờ dần kèm trượt nhẹ từ phải. Tắt hiệu ứng thì hiện ngay.
class FadeSlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const FadeSlidePageTransitionsBuilder();

  @override
  Duration get transitionDuration => Motion.page;

  @override
  Duration get reverseTransitionDuration => Motion.pageExit;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduceMotion(context)) return child;
    final curved = CurvedAnimation(
      parent: animation,
      curve: Motion.enter,
      reverseCurve: Motion.exit,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.06, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

/// Hiện dần và trượt lên nhẹ khi xuất hiện; [index] làm các thẻ lần lượt vào.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.index = 0,
    this.animate = true,
  });

  final Widget child;
  final int index;

  /// false: hiện ngay, cho mục của danh sách lười đã hiện một lần rồi.
  final bool animate;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  // Thẻ sau vào trễ hơn một nhịp; tổng cộng không quá 300 ms.
  late final int _delay = 30 * widget.index.clamp(0, 3);
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Motion.state + Duration(milliseconds: _delay),
  );
  late final CurvedAnimation _t = CurvedAnimation(
    parent: _c,
    curve: Interval(
      _delay / (Motion.state.inMilliseconds + _delay),
      1,
      curve: Motion.enter,
    ),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context) || (!widget.animate && _c.isDismissed)) {
      _c.value = 1;
    } else if (_c.isDismissed) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _t,
      child: AnimatedBuilder(
        animation: _t,
        child: widget.child,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, 12 * (1 - _t.value)),
          child: child,
        ),
      ),
    );
  }
}

/// Thu nhỏ nhẹ khi ngón tay chạm xuống, không chặn thao tác của con.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down && widget.enabled && !reduceMotion(context) ? 0.98 : 1,
        duration: motionDuration(context, Motion.press),
        curve: Motion.enter,
        child: widget.child,
      ),
    );
  }
}

/// Lớp sáng chạy ngang qua các khối [SkeletonBox]. Tắt hiệu ứng thì đứng yên.
/// Đây là hiệu ứng lặp duy nhất của app; nó dừng khi khung xương bị gỡ.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});

  final Widget child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  bool? _running;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final run = !reduceMotion(context);
    if (run == _running) return;
    _running = run;
    if (run) {
      _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!(_running ?? false)) return widget.child;
    final base = Theme.of(context).colorScheme.outlineVariant;
    final light = Theme.of(context).colorScheme.surface;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (rect) => LinearGradient(
            colors: [base, Color.lerp(base, light, 0.65)!, base],
            stops: const [0.25, 0.5, 0.75],
            transform: _SlideGradient(_c.value),
          ).createShader(rect),
          child: child,
        ),
      ),
    );
  }
}

class _SlideGradient extends GradientTransform {
  const _SlideGradient(this.t);

  final double t;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * (t * 2 - 1), 0, 0);
}

/// Khối xám của màn đang tải.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({super.key, this.width, this.height = 14, this.radius = 8});

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.outlineVariant,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// Khung chung của một thẻ đang tải: cùng bo góc, viền và vùng ảnh như thẻ thật.
class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard({required this.photoHeight, required this.lines});

  final double photoHeight;
  final List<Widget> lines;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonBox(height: photoHeight, radius: 0),
          Padding(
            padding: const EdgeInsets.all(Space.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: lines,
            ),
          ),
        ],
      ),
    );
  }
}

/// Danh sách khách sạn đang tải.
class HotelListSkeleton extends StatelessWidget {
  const HotelListSkeleton({super.key, this.count = 3});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Đang tải danh sách khách sạn',
      excludeSemantics: true,
      child: Shimmer(
        child: Column(
          children: [
            for (var i = 0; i < count; i++) ...[
              const _SkeletonCard(
                photoHeight: lowPhotoHeight,
                lines: [
                  SkeletonBox(width: 190, height: 18),
                  SizedBox(height: Space.s),
                  SkeletonBox(width: 120),
                  SizedBox(height: Space.l),
                  Row(
                    children: [
                      SkeletonBox(width: 110, height: 20),
                      Spacer(),
                      SkeletonBox(width: 90, height: 28, radius: 10),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: Space.m),
            ],
          ],
        ),
      ),
    );
  }
}

/// Danh sách hạng phòng đang tải.
class OfferListSkeleton extends StatelessWidget {
  const OfferListSkeleton({super.key, this.count = 2});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Đang tải hạng phòng',
      excludeSemantics: true,
      child: Shimmer(
        child: Column(
          children: [
            for (var i = 0; i < count; i++) ...[
              _SkeletonCard(
                photoHeight: offerPhotoHeight,
                lines: [
                  const SkeletonBox(width: 160, height: 20),
                  const SizedBox(height: Space.s),
                  const SkeletonBox(),
                  const SizedBox(height: Space.m),
                  const SkeletonBox(width: 140, height: 24),
                  const SizedBox(height: Space.m),
                  SkeletonBox(
                    height: 54,
                    radius: Radii.control,
                    width: MediaQuery.sizeOf(context).width,
                  ),
                ],
              ),
              const SizedBox(height: Space.m),
            ],
          ],
        ),
      ),
    );
  }
}

/// Dấu tích đặt thành công: hiện và phóng nhẹ một lần, kèm rung nhẹ.
class SuccessBadge extends StatefulWidget {
  const SuccessBadge({super.key});

  @override
  State<SuccessBadge> createState() => _SuccessBadgeState();
}

class _SuccessBadgeState extends State<SuccessBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Motion.page,
  );
  late final CurvedAnimation _t = CurvedAnimation(
    parent: _c,
    curve: Motion.enter,
  );

  @override
  void initState() {
    super.initState();
    HapticFeedback.mediumImpact();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _c.value = 1;
    } else if (_c.isDismissed) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Đặt phòng thành công',
      excludeSemantics: true,
      child: Center(
        child: FadeTransition(
          opacity: _t,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.8, end: 1).animate(_t),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.secondary,
                shape: BoxShape.circle,
              ),
              child: SizedBox.square(
                dimension: 72,
                child: Icon(
                  Icons.check_rounded,
                  size: 44,
                  color: c.onSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hiệu ứng được chạy hay không: khách không bật giảm chuyển động và màn đang hiện
/// (tab khác hoặc màn khác che thì [TickerMode] tắt).
bool motionActive(BuildContext context) =>
    !reduceMotion(context) && TickerMode.valuesOf(context).enabled;

/// Nền cho hiệu ứng thu hút: chạy [beats] nhịp rồi dừng, màn hiện lại thì chạy lại.
mixin _Beats<T extends StatefulWidget>
    on State<T>, SingleTickerProviderStateMixin<T> {
  Duration get beat;
  int get beats;

  late final AnimationController _beat = AnimationController(
    vsync: this,
    duration: beat,
  );
  bool _active = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = motionActive(context);
    if (active == _active) return;
    _active = active;
    if (active) {
      _beat
        ..value = 0
        ..repeat(count: beats);
    } else {
      _beat
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _beat.dispose();
    super.dispose();
  }
}

/// Một vệt sáng quét ngang qua [child] khi màn hiện ra.
class ShineBadge extends StatefulWidget {
  const ShineBadge({super.key, required this.child, this.radius = Radii.card});

  final Widget child;
  final double radius;

  @override
  State<ShineBadge> createState() => _ShineBadgeState();
}

class _ShineBadgeState extends State<ShineBadge>
    with SingleTickerProviderStateMixin, _Beats {
  @override
  Duration get beat => const Duration(milliseconds: 800);

  @override
  int get beats => 1;

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).colorScheme.surface;
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: Stack(
          children: [
            widget.child,
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _beat,
                  // Ngoài lúc quét thì không vẽ gì đè lên chữ.
                  builder: (context, band) =>
                      _beat.isAnimating ? band! : const SizedBox.shrink(),
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(-1, 0),
                      end: const Offset(1, 0),
                    ).animate(_beat),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            light.withValues(alpha: 0),
                            light.withValues(alpha: 0.55),
                            light.withValues(alpha: 0),
                          ],
                          stops: const [0.3, 0.5, 0.7],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Chấm tròn toả vòng vài nhịp rồi đứng yên.
class PulseDot extends StatefulWidget {
  const PulseDot({super.key, required this.color, this.size = 8});

  final Color color;
  final double size;

  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot>
    with SingleTickerProviderStateMixin, _Beats {
  @override
  Duration get beat => const Duration(milliseconds: 1200);

  @override
  int get beats => 3;

  @override
  Widget build(BuildContext context) {
    final dot = DecoratedBox(
      decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      child: SizedBox.square(dimension: widget.size),
    );
    return RepaintBoundary(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: FadeTransition(
              // Đứng yên ở giá trị 0: vòng trùng khít sau chấm, không thấy.
              opacity: Tween<double>(begin: 0.6, end: 0).animate(_beat),
              child: ScaleTransition(
                scale: Tween<double>(begin: 1, end: 2.4).animate(_beat),
                child: dot,
              ),
            ),
          ),
          dot,
        ],
      ),
    );
  }
}
