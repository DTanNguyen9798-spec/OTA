import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import 'booking_detail.dart';
import 'booking_list.dart';
import 'desk_action.dart';
import 'format.dart';

/// Quá mốc này backend gửi thêm SMS/Zalo, nên banner đổi sang màu báo động.
const escalationAfter = Duration(seconds: 60);

/// Nằm trên mọi tab tới khi đơn được nhận. Thứ tự theo [FrontDeskStore.newBookings].
class NewBookingBanner extends StatelessWidget {
  const NewBookingBanner({super.key, required this.store, this.viewing});

  final FrontDeskStore store;

  /// Đặt trong khung chi tiết: bỏ qua đơn đang xem, và chạm vào thân không mở gì
  /// (khỏi chồng khung lên khung).
  final String? viewing;

  @override
  Widget build(BuildContext context) {
    final pending = [
      for (final b in store.newBookings)
        if (b.id != viewing) b,
    ];
    if (pending.isEmpty) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final booking = pending.first;
    final stay = booking.stays.first;
    // Giờ máy này chậm hơn máy chủ thì không đếm số âm.
    // Màu báo động theo đơn chờ lâu nhất, kể cả khi nó không đứng đầu.
    final oldest = pending
        .map((b) => b.waitingSince!)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final since = store.now.difference(booking.waitingSince!);
    final waited = since.isNegative ? Duration.zero : since;
    final late = store.now.difference(oldest) >= escalationAfter;
    final background = late ? scheme.error : scheme.tertiaryContainer;
    final foreground = late ? scheme.onError : scheme.onTertiaryContainer;
    final more = pending.length > 1 ? ' (còn ${pending.length - 1} đơn)' : '';

    return Material(
      color: background,
      child: InkWell(
        onTap: viewing != null
            ? null
            : () => showBookingDetail(context, store, booking.id),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final info = DefaultTextStyle(
                style: text.bodyMedium!.copyWith(color: foreground),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Đơn mới ${booking.code}$more',
                      style: text.titleMedium!.copyWith(
                        color: foreground,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${formatRange(stay.startsAt, stay.endsAt, store.now)} · '
                      '${describeTypes(booking)}',
                    ),
                    Text('Đã chờ ${formatWaiting(waited)}'),
                  ],
                ),
              );
              final accept = FilledButton(
                key: const ValueKey('acknowledge'),
                style: FilledButton.styleFrom(
                  backgroundColor: foreground,
                  foregroundColor: background,
                  minimumSize: const Size(112, 52),
                ),
                onPressed: store.busy
                    ? null
                    : () => runDeskAction(
                        context,
                        () => store.acknowledge(booking),
                      ),
                child: const Text('Nhận đơn'),
              );
              // Màn ngang thấp: khung thông báo chỉ cỡ 100-150px, nút phải nằm
              // bên phải, sát mép trên để thấy ngay mà không cuộn. Còn lại,
              // màn hẹp hoặc chữ to thì nút xuống dưới, không thì chữ bị ép
              // thành cột cao che hết lời nhắc và sơ đồ phòng.
              final screen = MediaQuery.sizeOf(context);
              final short = screen.height < 500 && screen.width > screen.height;
              final scale = MediaQuery.textScalerOf(context).scale(1);
              if (!short && constraints.maxWidth / scale < 320) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [info, accept],
                );
              }
              return Row(
                crossAxisAlignment: short
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                spacing: 12,
                children: [
                  Expanded(child: info),
                  accept,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
