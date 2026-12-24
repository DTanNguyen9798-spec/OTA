import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import 'booking_detail.dart';
import 'format.dart';

/// Nhắc quầy phòng nào sắp hết giờ, nằm trên mọi tab. Chỉ hiện số phòng và mã đơn,
/// không hiện gì về khách. Không gửi tin cho khách, không reo chuông.
class EndingSoonBanner extends StatelessWidget {
  const EndingSoonBanner({super.key, required this.store});

  final FrontDeskStore store;

  @override
  Widget build(BuildContext context) {
    final ending = store.endingSoon;
    if (ending.isEmpty) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final now = store.now;

    return Material(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        // Xuống dòng cho đủ chữ; nhiều phòng cùng trả lúc 12:00 thì cuộn trong
        // khung cao khoảng hai dòng, không đẩy sơ đồ phòng ra khỏi màn hình.
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.textScalerOf(context).scale(104),
          ),
          child: SingleChildScrollView(
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Sắp hết giờ (${ending.length})',
                    style: Theme.of(context).textTheme.titleSmall!
                        .copyWith(color: scheme.onSecondaryContainer),
                  ),
                  for (final (room, stay) in ending)
                    ActionChip(
                      key: ValueKey('endingSoon-${room.code}'),
                      label: Text(
                        'Phòng ${room.code} · ${store.bookingOf(stay).code} · '
                        'còn ${formatDuration(stay.endsAt.difference(now))}',
                        softWrap: true,
                        // Chip ép nhãn một dòng: không nới thì mất phần "còn N phút".
                        maxLines: 3,
                      ),
                      onPressed: () => showBookingDetail(
                        context,
                        store,
                        store.bookingOf(stay).id,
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
