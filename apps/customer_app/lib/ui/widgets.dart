import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/exceptions.dart';
import '../domain/models.dart';
import 'app_scope.dart';
import 'format.dart';
import 'motion.dart';
import 'theme.dart';

String amenityLabel(Amenity a) => switch (a) {
  Amenity.aircon => 'Máy lạnh',
  Amenity.wifi => 'Wi-Fi',
  Amenity.tv => 'TV',
  Amenity.hotWater => 'Nước nóng',
  Amenity.fridge => 'Tủ lạnh',
  Amenity.soundproof => 'Cách âm',
  Amenity.bathtub => 'Bồn tắm',
  Amenity.parking => 'Chỗ để xe',
};

IconData amenityIcon(Amenity a) => switch (a) {
  Amenity.aircon => Icons.ac_unit,
  Amenity.wifi => Icons.wifi,
  Amenity.tv => Icons.tv,
  Amenity.hotWater => Icons.hot_tub_outlined,
  Amenity.fridge => Icons.kitchen_outlined,
  Amenity.soundproof => Icons.volume_off_outlined,
  Amenity.bathtub => Icons.bathtub_outlined,
  Amenity.parking => Icons.local_parking,
};

/// Nhãn nhỏ bo tròn, tự xuống dòng khi chật.
class Pill extends StatelessWidget {
  const Pill(
    this.text, {
    super.key,
    this.icon,
    this.leading,
    this.tone = PillTone.neutral,
  });

  final String text;
  final IconData? icon;

  /// Thay chỗ [icon] khi có (vd. [PulseDot]).
  final Widget? leading;
  final PillTone tone;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final (bg, fg) = switch (tone) {
      // Còn phòng, đã xác nhận, sắp tới.
      PillTone.neutral => (c.secondaryContainer, c.onSecondaryContainer),
      PillTone.accent => (c.tertiaryContainer, c.onTertiaryContainer),
      PillTone.muted => (
        c.outlineVariant.withValues(alpha: 0.5),
        c.onSurfaceVariant,
      ),
      PillTone.danger => (c.errorContainer, c.onErrorContainer),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: 8),
            ] else if (icon != null) ...[
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                text,
                style: TextStyle(
                  color: fg,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum PillTone { neutral, accent, muted, danger }

/// Giá; kèm nhãn "giá mẫu" khi app chạy dữ liệu mẫu.
class SamplePrice extends StatelessWidget {
  const SamplePrice({
    super.key,
    required this.price,
    this.prefix,
    this.suffix,
    this.large = false,
    this.priceSize = 20,
  });

  /// null: khách sạn chưa có bảng giá. Hiện chữ trung tính, không đoán giá.
  final int? price;
  final String? prefix;
  final String? suffix;
  final bool large;

  /// Cỡ chữ con số; trang khách sạn dùng 22.
  final double priceSize;

  /// Chữ hiện khi chưa có giá.
  static const noPriceText = 'Chưa có giá';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final price = this.price;
    final sample = AppScope.of(context).repository.isSample;
    if (price == null) {
      return Text(
        noPriceText,
        style: TextStyle(
          color: c.onSurfaceVariant,
          fontSize: large ? 16 : 14,
          fontWeight: FontWeight.w600,
        ),
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          if (prefix != null)
            TextSpan(
              text: '$prefix ',
              style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
            ),
          TextSpan(
            text: formatPrice(price),
            style: TextStyle(
              color: c.primary,
              fontSize: priceSize,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (suffix != null)
            TextSpan(
              text: ' $suffix',
              style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
            ),
          if (sample)
            TextSpan(
              text: ' · giá mẫu',
              style: TextStyle(
                color: c.onSurfaceVariant,
                fontSize: 13,
                fontStyle: FontStyle.italic,
              ),
            ),
        ],
      ),
    );
  }
}

/// Ô vuông chữ cái đầu của khách sạn, thay cho ảnh.
class Monogram extends StatelessWidget {
  const Monogram(this.name, {super.key, this.size = 52});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.3),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c.primaryContainer, c.tertiaryContainer],
        ),
      ),
      child: Text(
        String.fromCharCode(name.runes.first),
        style: TextStyle(
          fontSize: size * 0.42,
          fontWeight: FontWeight.w800,
          color: c.onPrimaryContainer,
        ),
      ),
    );
  }
}

/// Hàng "nhãn: giá trị" tự xuống dòng ở cỡ chữ lớn.
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: Text(label, style: TextStyle(color: c.onSurfaceVariant)),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 6,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: c.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.onSurfaceVariant, fontSize: 15),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ô chọn lớn, chữ tự xuống dòng; dùng cho loại ở và tab đơn.
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
    this.icon,
    this.iconColor,
  });

  final IconData? icon;
  final Color? iconColor;
  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Pressable(
        // Nền của [Ink] vẽ lên Material gần nhất: có Material riêng thì nó cuộn và
        // bị cắt cùng ô, không tràn ra ngoài vùng cuộn của bảng chọn.
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            borderRadius: BorderRadius.circular(Radii.control),
            child: Ink(
              padding: EdgeInsets.symmetric(
                horizontal: 8,
                // Có biểu tượng thì đệm mỏng hơn, để thẻ tìm không cao thêm nhiều.
                vertical: icon == null ? 12 : 8,
              ),
              decoration: BoxDecoration(
                color: selected ? c.primaryContainer : c.surface,
                borderRadius: BorderRadius.circular(Radii.control),
                border: Border.all(
                  color: selected ? c.primary : c.outlineVariant,
                  width: selected ? 1.5 : 1,
                ),
              ),
              child: ConstrainedBox(
                // Cộng đệm dọc 12 mỗi bên thành vùng chạm 48.
                constraints: const BoxConstraints(
                  minHeight: minTouchTarget - 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      _BounceIcon(icon!, color: iconColor, bounce: selected),
                    ],
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: selected ? c.onPrimaryContainer : c.onSurface,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Biểu tượng nảy một lần lúc ô vừa được chọn.
class _BounceIcon extends StatefulWidget {
  const _BounceIcon(this.icon, {this.color, required this.bounce});

  final IconData icon;
  final Color? color;
  final bool bounce;

  @override
  State<_BounceIcon> createState() => _BounceIconState();
}

class _BounceIconState extends State<_BounceIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Motion.page,
  );
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1, end: 1.25), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 1.25, end: 1), weight: 1),
  ]).animate(_c);

  @override
  void didUpdateWidget(_BounceIcon old) {
    super.didUpdateWidget(old);
    if (widget.bounce && !old.bounce && !reduceMotion(context)) {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ScaleTransition(
      scale: _scale,
      child: Icon(widget.icon, size: 20, color: widget.color),
    ),
  );
}

/// Hàng các [ChoiceTile] cao bằng nhau, chia đều bề ngang. Màn hẹp mà chữ rất to thì
/// xếp dọc, để chữ và giờ không bị ngắt giữa chừng.
class ChoiceRow extends StatelessWidget {
  const ChoiceRow({super.key, required this.tiles});

  final List<ChoiceTile> tiles;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    if (MediaQuery.sizeOf(context).width / scale < 180) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            tiles[i],
          ],
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: tiles[i]),
          ],
        ],
      ),
    );
  }
}

/// Câu báo cho người dùng từ một lỗi bất kỳ. Không hiện chi tiết kỹ thuật.
String errorMessage(Object? error) =>
    error is BookingException ? error.message : 'Có lỗi xảy ra, hãy thử lại.';

/// Lỗi mạng hoặc máy chủ: tải lại hỏng thì dữ liệu đang hiện vẫn dùng được.
/// Lỗi nói rõ dữ liệu không còn đúng (khung giờ, khách sạn) thì không.
bool keepsShownData(Object? error) =>
    error is NetworkException || error is ServerException;

/// Tải lại hỏng nhưng dữ liệu cũ vẫn đang hiện.
class StaleNotice extends StatelessWidget {
  const StaleNotice({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Expanded(child: Text('Chưa cập nhật được danh sách.')),
        TextButton(onPressed: onRetry, child: const Text('Thử lại')),
      ],
    );
  }
}

/// Đóng hộp thoại đúng một lần: bấm hai lần không đóng luôn màn phía dưới.
void popOnce<T>(BuildContext context, T result) {
  if (ModalRoute.of(context)?.isCurrent ?? true) {
    Navigator.pop(context, result);
  }
}

/// Không tải được dữ liệu: nói lý do và cho thử lại.
class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.error, required this.onRetry});

  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off, size: 40, color: c.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              errorMessage(error),
              textAlign: TextAlign.center,
              style: TextStyle(color: c.onSurfaceVariant, fontSize: 15),
            ),
            const SizedBox(height: 14),
            OutlinedButton(onPressed: onRetry, child: const Text('Thử lại')),
          ],
        ),
      ),
    );
  }
}

/// Nhắc mang giấy tờ lúc nhận phòng.
const idCheckNote = 'Khách sạn cần xem giấy tờ để khai báo lưu trú.';

/// Khách không có tài khoản: đơn gắn với mã ẩn danh của máy (device_key.dart).
const deviceOnlyNotice =
    'Đơn gắn với máy này, không có tài khoản. Đổi máy hoặc xoá app là mất '
    '"Đơn của tôi", hãy ghi lại mã đơn và mã check-in.';
