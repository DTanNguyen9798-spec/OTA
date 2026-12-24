import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// Cảnh báo "Full Day" trên màn lễ tân (xem [FrontDeskStore.fullDays]). Chỉ nhắc,
/// không chặn đặt phòng. Chỉ hiện ngày, hạng và số đếm, không hiện gì về khách.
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
        // Cao khoảng hai, ba dòng; nhiều cảnh báo thì cuộn trong khung này. Chữ
        // dài thì xuống dòng, không bị cắt ngang.
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.textScalerOf(context).scale(60),
          ),
          child: SingleChildScrollView(
            child: DefaultTextStyle.merge(
              style: TextStyle(color: scheme.onErrorContainer),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 8,
                  children: [
                    Text(
                      'Full Day (${alerts.length})',
                      style: Theme.of(context).textTheme.titleSmall!
                          .copyWith(color: scheme.onErrorContainer),
                    ),
                    for (final alert in alerts)
                      Text(
                        key: ValueKey(
                          'fullDay-${alert.type.code}-${alert.date.year}'
                          '${_two(alert.date.month)}${_two(alert.date.day)}',
                        ),
                        '${_two(alert.date.day)}/${_two(alert.date.month)} · '
                        '${alert.type.label} · theo ngày '
                        '${alert.dayStays}/${alert.totalRooms} phòng · '
                        'còn ${alert.otherStays} đơn giờ/đêm',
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
