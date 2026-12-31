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
  done('Đã xong', 'Chưa có đơn nào hoàn tất'),
  cancelled('Đã huỷ', 'Không có đơn đã huỷ');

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
    return booking.status == BookingStatus.cancelled ? cancelled : done;
  }
}

/// Lát cắt theo ngày khách sạn, ngang qua các nhóm của [BookingFilter].
enum TodaySlice {
  arriving('Đến hôm nay', 'Hôm nay không có khách đến'),
  departing('Trả hôm nay', 'Hôm nay không có khách trả phòng');

  const TodaySlice(this.label, this.emptyText);
  final String label;
  final String emptyText;

  /// [now] là giờ khách sạn. Đơn huỷ, hết hạn và lượt huỷ, không đến thì không tính.
  bool matches(Booking booking, DateTime now) =>
      booking.status != BookingStatus.cancelled &&
      booking.status != BookingStatus.expired &&
      booking.stays.any((s) {
        if (s.status == StayStatus.cancelled || s.status == StayStatus.noShow) {
          return false;
        }
        final at = this == arriving ? s.startsAt : s.checkedOutAt ?? s.endsAt;
        return at.year == now.year &&
            at.month == now.month &&
            at.day == now.day;
      });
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
  TodaySlice? _slice;
  StayType? _type;
  String? _channel;

  /// Đang mở phần chọn loại đặt, kênh.
  bool _more = false;

  void _clearFilters() => setState(() {
    _slice = null;
    _type = null;
    _channel = null;
  });

  static final _spaces = RegExp(r'\s');

  bool _matches(Booking booking, String query) =>
      booking.code.toLowerCase().contains(query) ||
      (booking.externalCode?.toLowerCase().contains(query) ?? false) ||
      booking.stays.any(
        (s) => s.roomCode?.toLowerCase().contains(query) ?? false,
      ) ||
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
    // Lựa chọn không còn trong dữ liệu thì bỏ qua.
    final types = [
      for (final t in StayType.values)
        if (all.any((b) => b.stays.any((s) => s.stayType == t))) t,
    ];
    final channels = {for (final b in all) b.channel}.toList()..sort();
    final type = types.contains(_type) ? _type : null;
    final channel = channels.contains(_channel) ? _channel : null;
    final slice = _slice;
    final filtered = slice != null || type != null || channel != null;

    bool narrowed(Booking b) =>
        (type == null || b.stays.any((s) => s.stayType == type)) &&
        (channel == null || b.channel == channel);
    bool inGroup(Booking b, BookingFilter filter) =>
        BookingFilter.of(b, now) == filter;
    // Khi tìm thì tìm trong mọi nhóm, lễ tân không cần biết đơn nằm ở đâu.
    final bookings =
        all
            .where(
              (b) => query.isNotEmpty
                  ? _matches(b, query)
                  : narrowed(b) &&
                        (slice?.matches(b, now) ?? inGroup(b, _filter)),
            )
            .toList()
          ..sort((a, b) => a.firstStart.compareTo(b.firstStart));
    // Chọn nhóm hay lọc gì cũng không giấu đơn mới: đơn chờ nhận đứng đầu, dưới mục
    // riêng. Số trên chip không tính chúng, nên khớp với số dòng của nhóm.
    final fresh = query.isEmpty ? widget.store.newBookings : const <Booking>[];
    if (query.isEmpty) bookings.removeWhere(widget.store.isNew);
    int count(bool Function(Booking) test) => all
        .where((b) => !widget.store.isNew(b) && narrowed(b) && test(b))
        .length;
    final label = slice?.label ?? _filter.label;
    final emptyText = slice?.emptyText ?? _filter.emptyText;
    // Booking là một dòng đơn, chuỗi là tên mục hoặc câu nhóm trống.
    final rows = <Object>[
      if (fresh.isNotEmpty) ...[
        'Đơn mới chờ nhận (${fresh.length})',
        ...fresh,
        '$label (${bookings.length})',
        if (bookings.isEmpty) emptyText,
        if (bookings.isEmpty && filtered) const _ClearFilters(),
      ],
      ...bookings,
    ];

    final groupChips = [
      for (final filter in BookingFilter.values)
        ChoiceChip(
          showCheckmark: false,
          label: Text('${filter.label} (${count((b) => inGroup(b, filter))})'),
          selected: slice == null && _filter == filter,
          onSelected: (_) => setState(() {
            _filter = filter;
            _slice = null;
          }),
        ),
    ];
    final sliceChips = <Widget>[
      // Bấm lại là bỏ lát cắt, về nhóm đang chọn trước đó.
      for (final s in TodaySlice.values)
        FilterChip(
          key: ValueKey('booking-today-${s.name}'),
          showCheckmark: false,
          label: Text('${s.label} (${count((b) => s.matches(b, now))})'),
          selected: slice == s,
          onSelected: (on) => setState(() => _slice = on ? s : null),
        ),
      FilterChip(
        key: const ValueKey('booking-filter-more'),
        avatar: const Icon(Icons.tune, size: 18),
        showCheckmark: false,
        label: const Text('Loại, kênh'),
        selected: _more,
        onSelected: (on) => setState(() => _more = on),
      ),
    ];
    // Bộ lọc phụ đang bật đứng đầu hàng, không bị cuộn khuất.
    final activeChips = <Widget>[
      if (type != null)
        InputChip(
          key: const ValueKey('booking-active-type'),
          label: Text(type.label),
          deleteButtonTooltipMessage: 'Bỏ lọc loại đặt',
          onDeleted: () => setState(() => _type = null),
        ),
      if (channel != null)
        InputChip(
          key: const ValueKey('booking-active-channel'),
          label: Text(channel),
          deleteButtonTooltipMessage: 'Bỏ lọc kênh',
          onDeleted: () => setState(() => _channel = null),
        ),
    ];

    // Cỡ chữ lớn hoặc màn thấp: ô tìm và nhóm tự cuộn trong tối đa nửa khung,
    // luôn chừa chỗ cho danh sách.
    return LayoutBuilder(
      builder: (context, constraints) {
        // Màn hẹp: mỗi hàng chip cuộn ngang, không xuống dòng chiếm chỗ danh sách.
        Widget chips(List<Widget> children) => constraints.maxWidth < 600
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(spacing: 8, children: children),
              )
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(spacing: 8, runSpacing: 8, children: children),
              );
        return Column(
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
                          hintText: 'Mã đơn, mã kênh, mã check-in, mã phòng, tên khách',
                          hintMaxLines: 3,
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    if (query.isEmpty) ...[
                      chips(groupChips),
                      const SizedBox(height: 4),
                      chips([...activeChips, ...sliceChips]),
                      if (_more) ...[
                        // Bấm lại chip đang chọn là bỏ lọc.
                        chips([
                          for (final t in types)
                            ChoiceChip(
                              key: ValueKey('booking-type-${t.name}'),
                              label: Text(t.label),
                              selected: type == t,
                              onSelected: (on) =>
                                  setState(() => _type = on ? t : null),
                            ),
                        ]),
                        chips([
                          for (final c in channels)
                            ChoiceChip(
                              key: ValueKey('booking-channel-$c'),
                              label: Text(c),
                              selected: channel == c,
                              onSelected: (on) =>
                                  setState(() => _channel = on ? c : null),
                            ),
                        ]),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            Expanded(
              child: FadeOnChange(
                value: (_filter, slice, type, channel, query.isEmpty),
                child: rows.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                query.isEmpty
                                    ? emptyText
                                    : 'Không tìm thấy đơn "${_query.trim()}"',
                                textAlign: TextAlign.center,
                              ),
                              if (query.isEmpty && filtered) _clearButton(),
                            ],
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
                          _ClearFilters() => Center(child: _clearButton()),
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
        );
      },
    );
  }

  Widget _clearButton() => TextButton(
    key: const ValueKey('booking-filter-clear'),
    onPressed: _clearFilters,
    child: const Text('Bỏ lọc'),
  );
}

/// Dòng nút "Bỏ lọc" dưới mục đơn mới.
class _ClearFilters {
  const _ClearFilters();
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
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text('${booking.guestLabel} · ${booking.code}')),
          // Màn hẹp hay phóng chữ: nhãn xuống dòng, không lấn mã đơn.
          if (status != null)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.28,
              ),
              child: Text(
                status,
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isNew ? FontWeight.w700 : null,
                ),
              ),
            ),
        ],
      ),
      subtitle: DefaultTextStyle.merge(
        style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${formatRange(first.startsAt, first.endsAt, store.now)}\n'
              '${describeRooms(booking)}',
            ),
            // Đủ chỗ thì giá nằm sát phải, hẹp quá thì xuống dòng.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                Text('${describeStayTypes(booking)} · ${booking.channel}'),
                // Cùng phạm vi xem với "Giá đã báo khách" ở chi tiết đơn.
                if (booking.quotedPriceVnd case final price?)
                  Text(
                    formatVnd(price),
                    key: ValueKey('booking-price-${booking.id}'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
              ],
            ),
            if (booking.nonRefundable)
              const Text(
                'Không hoàn tiền',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
          ],
        ),
      ),
      isThreeLine: true,
      // Dòng nào cũng một mũi tên, để cột giá thẳng hàng.
      trailing: const Icon(Icons.chevron_right),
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
