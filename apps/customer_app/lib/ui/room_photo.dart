import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// Chiều cao khối ảnh ở danh sách và hạng phòng khi chưa có ảnh.
const lowPhotoHeight = 88.0;

/// Nền giữ chỗ ở thẻ hạng phòng: thấp để hạng thứ hai lộ ra ở màn đầu.
const offerPhotoHeight = 64.0;

/// Vùng ảnh của thẻ khách sạn/hạng phòng.
///
/// Không có [imageUrl] thì chỉ là khối gradient thấp cao [placeholderHeight] (ảnh
/// khách sạn hiện chưa truyền URL). Có URL thì cao [height]; ảnh lỗi hoặc đang tải
/// rơi về cùng nền gradient.
/// [heroTag] chỉ có tác dụng khi có ảnh.
class RoomPhoto extends StatelessWidget {
  const RoomPhoto({
    super.key,
    required this.seed,
    this.imageUrl,
    this.height = 132,
    this.placeholderHeight = lowPhotoHeight,
    this.heroTag,
    this.badge,
    this.dimmed = false,
    this.onError,
  });

  /// Ảnh tải lỗi; gọi trong lúc dựng khung hình, không gọi `setState` thẳng.
  final VoidCallback? onError;

  /// Chuỗi (tên) để chọn màu nền ổn định cho cùng một mục.
  final String seed;
  final String? imageUrl;
  final double height;
  final double placeholderHeight;
  final Object? heroTag;

  /// Nhãn đặt ở góc dưới trái (vd. số phòng còn).
  final Widget? badge;

  /// Làm mờ khi hết phòng.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final url = imageUrl;
    final placeholder = _Placeholder(seed: seed);
    final hasUrl = url != null && url.isNotEmpty;
    Widget photo = !hasUrl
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
            errorBuilder: (_, _, _) {
              onError?.call();
              return placeholder;
            },
            frameBuilder: (context, child, frame, sync) => sync
                ? child
                : AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: motionDuration(context, Motion.state),
                    curve: Motion.enter,
                    child: child,
                  ),
          );
    if (heroTag != null && hasUrl) {
      // Tắt hiệu ứng thì ảnh không bay giữa hai màn.
      photo = HeroMode(
        enabled: !reduceMotion(context),
        child: Hero(tag: heroTag!, child: photo),
      );
    }
    return SizedBox(
      height: hasUrl ? height : placeholderHeight,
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
  const _Placeholder({required this.seed});

  final String seed;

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
