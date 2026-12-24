import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// Vùng ảnh của thẻ khách sạn/hạng phòng.
///
/// Không có [imageUrl] thì hiện nền gradient và biểu tượng (ảnh khách sạn hiện
/// chưa truyền URL). Ảnh lỗi hoặc đang tải cũng rơi về nền này.
/// [heroTag] chỉ có tác dụng khi có ảnh.
class RoomPhoto extends StatelessWidget {
  const RoomPhoto({
    super.key,
    required this.seed,
    this.imageUrl,
    this.icon = Icons.king_bed_outlined,
    this.height = 132,
    this.heroTag,
    this.badge,
    this.dimmed = false,
  });

  /// Chuỗi (tên) để chọn màu nền ổn định cho cùng một mục.
  final String seed;
  final String? imageUrl;
  final IconData icon;
  final double height;
  final Object? heroTag;

  /// Nhãn đặt ở góc dưới trái (vd. số phòng còn).
  final Widget? badge;

  /// Làm mờ khi hết phòng.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final url = imageUrl;
    final placeholder = _Placeholder(seed: seed, icon: icon);
    Widget photo = url == null || url.isEmpty
        ? placeholder
        : Image.network(
            url,
            fit: BoxFit.cover,
            width: double.infinity,
            height: height,
            // Không giải mã ảnh lớn hơn bề ngang màn hình.
            cacheWidth:
                (MediaQuery.sizeOf(context).width *
                        MediaQuery.devicePixelRatioOf(context))
                    .round(),
            semanticLabel: seed,
            errorBuilder: (_, _, _) => placeholder,
            frameBuilder: (context, child, frame, sync) => sync
                ? child
                : AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: motionDuration(context, Motion.state),
                    curve: Motion.enter,
                    child: child,
                  ),
          );
    if (heroTag != null && url != null && url.isNotEmpty) {
      // Tắt hiệu ứng thì ảnh không bay giữa hai màn.
      photo = HeroMode(
        enabled: !reduceMotion(context),
        child: Hero(tag: heroTag!, child: photo),
      );
    }
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Ảnh là trang trí, tên đã có trong chữ của thẻ.
          ExcludeSemantics(child: photo),
          if (dimmed) ColoredBox(color: c.surface.withValues(alpha: 0.45)),
          if (badge != null)
            Positioned(
              left: 12,
              bottom: 12,
              right: 12,
              child: Align(alignment: Alignment.bottomLeft, child: badge),
            ),
        ],
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.seed, required this.icon});

  final String seed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final n = seed.codeUnits.fold<int>(0, (a, b) => a + b) % 3;
    final (a, b) = switch (n) {
      0 => (c.primaryContainer, c.tertiaryContainer),
      1 => (c.tertiaryContainer, c.primaryContainer),
      _ => (c.primaryContainer, c.primary.withValues(alpha: 0.35)),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [a, b],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: -30,
            top: -30,
            child: _Disc(size: 120, color: c.surface.withValues(alpha: 0.18)),
          ),
          Positioned(
            left: -20,
            bottom: -40,
            child: _Disc(size: 110, color: c.surface.withValues(alpha: 0.12)),
          ),
          Center(
            child: Icon(
              icon,
              size: 44,
              color: c.onPrimaryContainer.withValues(alpha: 0.75),
            ),
          ),
        ],
      ),
    );
  }
}

class _Disc extends StatelessWidget {
  const _Disc({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    child: SizedBox.square(dimension: size),
  );
}
