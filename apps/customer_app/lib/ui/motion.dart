import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Nhịp khoảng cách dùng chung cho mọi màn.
abstract final class Space {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 20;
  static const double xxl = 28;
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
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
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
class FadeSlideIn extends StatelessWidget {
  const FadeSlideIn({super.key, required this.child, this.index = 0});

  final Widget child;
  final int index;

  @override
  Widget build(BuildContext context) {
    if (reduceMotion(context)) return child;
    final delay = Duration(milliseconds: 40 * index.clamp(0, 5));
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 240) + delay,
      curve: Interval(
        delay.inMilliseconds / (240 + delay.inMilliseconds),
        1,
        curve: Curves.easeOutCubic,
      ),
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 12 * (1 - t)),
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
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Lớp sáng chạy ngang qua các khối [SkeletonBox]. Tắt hiệu ứng thì đứng yên.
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
    return AnimatedBuilder(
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
                photoHeight: 132,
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
                photoHeight: 120,
                lines: [
                  const SkeletonBox(width: 160, height: 20),
                  const SizedBox(height: Space.s),
                  const SkeletonBox(),
                  const SizedBox(height: Space.m),
                  const SkeletonBox(width: 140, height: 24),
                  const SizedBox(height: Space.m),
                  SkeletonBox(
                    height: 54,
                    radius: 16,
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

/// Dấu tích đặt thành công: bật ra kèm vòng sóng, rung nhẹ một lần.
class SuccessBadge extends StatefulWidget {
  const SuccessBadge({super.key});

  @override
  State<SuccessBadge> createState() => _SuccessBadgeState();
}

class _SuccessBadgeState extends State<SuccessBadge> {
  @override
  void initState() {
    super.initState();
    HapticFeedback.mediumImpact();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    Widget badge(double pop, double ring) => SizedBox(
      width: 88,
      height: 88,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (ring > 0)
            Opacity(
              opacity: (1 - ring) * 0.45,
              child: Transform.scale(
                scale: 0.8 + ring * 0.5,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: c.primary, width: 3),
                  ),
                  child: const SizedBox.square(dimension: 88),
                ),
              ),
            ),
          Transform.scale(
            scale: pop,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.primary,
                shape: BoxShape.circle,
              ),
              child: SizedBox.square(
                dimension: 64,
                child: Icon(Icons.check_rounded, size: 40, color: c.onPrimary),
              ),
            ),
          ),
        ],
      ),
    );

    final child = reduceMotion(context)
        ? badge(1, 0)
        : TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 800),
            builder: (context, t, _) => badge(
              Curves.easeOutBack.transform((t * 1.6).clamp(0, 1)),
              Curves.easeOut.transform(t),
            ),
          );
    return Semantics(
      label: 'Đặt phòng thành công',
      excludeSemantics: true,
      child: Center(child: child),
    );
  }
}
