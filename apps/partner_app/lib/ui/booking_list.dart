import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';
import 'booking_detail.dart';
import 'format.dart';
import 'motion.dart';

enum BookingFilter {
  unsettled('Chưa chốt', 'Không có đơn quá giờ chưa chốt'),
  arriving('Sắp đến', 'Không có khách sắp đến'),
  inHouse('Đang ở', 'Không có khách đang ở'),
  done('Đã xong', 'Chưa có đơn nào hoàn tất');

  const BookingFilter(this.label, this.emptyText);
  final String label;
  final String emptyText;

  /// Booking nhiều phòng nằm ở nhóm còn việc phải làm. Mỗi đơn chỉ thuộc một nhóm,
  /// và chỉ cần một lượt đã hết giờ mà chưa nhận hoặc chưa trả phòng là đơn vào
  /// [unsettled] (cùng nghĩa với `unsettled=true` của `GET /bookings`).
  static BookingFilter of(Booking booking, DateTime now) {
    final overdue = booking.stays.any(
      (s) =>
          (s.status == StayStatus.reserved ||
              s.status == StayStatus.checkedIn) &&
          now.isAfter(s.endsAt),
    );
    if (overdue) return unsettled;
    final statuses = booking.stays.map((s) => s.status);
    if (statuses.contains(StayStatus.reserved)) return arriving;
    if (statuses.contains(StayStatus.checkedIn)) return inHouse;
    return done;
  }
}

class BookingList extends StatefulWidget {
  const BookingList({super.key, required this.store});

  final FrontDeskStore store;

  @override
  State<BookingList> createState() => _BookingListState();
}

class _BookingListState extends State<BookingList> {
  BookingFilter _filter = BookingFilter.arriving;
  String _query = '';

  static final _spaces = RegExp(r'\s');

  bool _matches(Booking booking, String query) =>
      booking.code.toLowerCase().contains(query) ||
      (booking.externalCode?.toLowerCase().contains(query) ?? false) ||
      booking.guestLabel.toLowerCase().contains(query) ||
      // App Khách hiện mã tách nhóm "123 456". Mã của đơn huỷ có thể đã cấp lại.
      (booking.status != BookingStatus.cancelled &&
          (booking.checkinCode?.contains(query.replaceAll(_spaces, '')) ??
              false));

  @override
  Widget build(BuildContext context) {
    final all = widget.store.bookings;
    final now = widget.store.now;
    final query = _query.trim().toLowerCase();
    // Khi tìm thì tìm trong mọi nhóm, lễ tân không cần biết đơn nằm ở đâu.
    final bookings =
        all
            .where(
              (b) => query.isEmpty
                  ? BookingFilter.of(b, now) == _filter
                  : _matches(b, query),
            )
            .toList()
          ..sort((a, b) => a.firstStart.compareTo(b.firstStart));
    // Chọn nhóm nào cũng không giấu đơn mới: đơn chờ nhận đứng đầu, dưới mục
    // riêng. Số trên chip không tính chúng, nên khớp với số dòng của nhóm.
    final fresh = query.isEmpty ? widget.store.newBookings : const <Booking>[];
    if (query.isEmpty) bookings.removeWhere(widget.store.isNew);
    int count(BookingFilter filter) => all
        .where(
          (b) => !widget.store.isNew(b) && BookingFilter.of(b, now) == filter,
        )
        .length;
    // Booking là một dòng đơn, chuỗi là tên mục hoặc câu nhóm trống.
    final rows = <Object>[
      if (fresh.isNotEmpty) ...[
        'Đơn mới chờ nhận (${fresh.length})',
        ...fresh,
        '${_filter.label} (${bookings.length})',
        if (bookings.isEmpty) _filter.emptyText,
      ],
      ...bookings,
    ];

    // Cỡ chữ lớn hoặc màn thấp: ô tìm và nhóm tự cuộn trong tối đa nửa khung,
    // luôn chừa chỗ cho danh sách.
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight / 2),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                    child: TextField(
                      onChanged: (value) => setState(() => _query = value),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Mã đơn, mã check-in hoặc biệt danh',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  if (query.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final filter in BookingFilter.values)
                            ChoiceChip(
                              showCheckmark: false,
                              label: Text('${filter.label} (${count(filter)})'),
                              selected: _filter == filter,
                              onSelected: (_) =>
                                  setState(() => _filter = filter),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: FadeOnChange(
              value: (_filter, query.isEmpty),
              child: rows.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          query.isEmpty
                              ? _filter.emptyText
                              : 'Không tìm thấy đơn "${_query.trim()}"',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      itemCount: rows.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) => switch (rows[index]) {
                        final Booking booking => _BookingRow(
                          store: widget.store,
                          booking: booking,
                        ),
                        final text => Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                          child: Text(
                            text as String,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BookingRow extends StatelessWidget {
  const _BookingRow({required this.store, required this.booking});

  final FrontDeskStore store;
  final Booking booking;

  @override
  Widget build(BuildContext context) {
    final first = booking.stays.first;
    final isNew = store.isNew(booking);
    final scheme = Theme.of(context).colorScheme;
    final status = switch (booking.status) {
      _ when isNew => 'Đơn mới',
      BookingStatus.held => 'Chờ xác nhận',
      BookingStatus.cancelled => 'Đã huỷ',
      BookingStatus.expired => 'Hết hạn',
      BookingStatus.confirmed => null,
    };
    return ListTile(
      tileColor: isNew ? scheme.tertiaryContainer : null,
      textColor: isNew ? scheme.onTertiaryContainer : null,
      onTap: () => showBookingDetail(context, store, booking.id),
      title: Text('${booking.guestLabel} · ${booking.code}'),
      subtitle: Text(
        '${formatRange(first.startsAt, first.endsAt, store.now)}\n'
        '${describeRooms(booking)}',
        style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      ),
      isThreeLine: true,
      trailing: status == null
          ? const Icon(Icons.chevron_right)
          // Màn hẹp hay phóng chữ: nhãn xuống dòng, không lấn mã đơn.
          : ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.28,
              ),
              child: Text(
                status,
                textAlign: TextAlign.end,
                style: isNew
                    ? const TextStyle(fontWeight: FontWeight.w700)
                    : null,
              ),
            ),
    );
  }
}

/// "2 Standard, 1 Deluxe".
String describeTypes(Booking booking) => [
  for (final type in {for (final s in booking.stays) s.type})
    if (booking.stays.where((s) => s.type == type).length case final n
        when n > 0)
      '$n ${type.label}',
].join(', ');

/// "2 Standard, 1 Deluxe · phòng 302".
String describeRooms(Booking booking) {
  final codes = booking.stays.map((s) => s.roomCode).nonNulls;
  final rooms = codes.isEmpty ? 'chưa xếp phòng' : 'phòng ${codes.join(', ')}';
  return '${describeTypes(booking)} · $rooms';
}
