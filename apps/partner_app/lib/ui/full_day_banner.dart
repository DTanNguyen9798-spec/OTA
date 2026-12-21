import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// Cảnh báo "Full Day" (nghiệp vụ mục 1): lượt theo ngày đã lấp hết một hạng mà ngày
/// đó vẫn còn khách giờ/đêm cùng hạng. Chỉ nhắc, không chặn đặt hay lưu. Chỉ hiện
/// ngày, hạng và số đếm, không hiện gì về khách.
class FullDayBanner extends StatelessWidget {
  const FullDayBanner({super.key, required this.store});

  final FrontDeskStore store;

  @override
  Widget build(BuildContext context) {
    final alerts = store.fullDays;
    if (alerts.isEmpty) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 8,
            children: [
              Text(
                'Full Day (${alerts.length})',
                style: Theme.of(context).textTheme.titleSmall!
                    .copyWith(color: scheme.onErrorContainer),
              ),
              for (final alert in alerts)
                Chip(
                  key: ValueKey(
                    'fullDay-${alert.type.code}-'
                    '${alert.date.year}${_two(alert.date.month)}'
                    '${_two(alert.date.day)}',
                  ),
                  label: Text(
                    '${_two(alert.date.day)}/${_two(alert.date.month)} · '
                    '${alert.type.label} · theo ngày '
                    '${alert.dayStays}/${alert.totalRooms} · '
                    'còn ${alert.otherStays} giờ/đêm',
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
