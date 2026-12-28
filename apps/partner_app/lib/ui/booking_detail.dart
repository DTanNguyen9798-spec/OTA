import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';
import '../data/payments_api.dart';
import 'desk_action.dart';
import 'format.dart';
import 'new_booking_banner.dart';
import 'payments_dialog.dart';
import 'room_picker.dart';
import 'stay_guests_dialog.dart';

Future<void> showBookingDetail(
  BuildContext context,
  FrontDeskStore store,
  String bookingId,
) {
  // Chốt xong một đơn cũ thì đơn rời danh sách của quầy: tải riêng để còn ghi thu. Đã
  // chuyển thì giữ luôn, vì bản tải riêng cũng nằm trong `store.booking`.
  var left = false;
  return _showDetail(
    context,
    store,
    bookingId,
    ListenableBuilder(
      listenable: store,
      // Tra lại theo id: mỗi lần tải là một bộ dữ liệu mới.
      builder: (_, _) {
        final booking = left ? null : store.booking(bookingId);
        if (booking != null) {
          return _BookingDetail(store: store, booking: booking);
        }
        left = true;
        return _FetchedDetail(store: store, bookingId: bookingId);
      },
    ),
  );
}

/// Như [showBookingDetail] nhưng tải riêng đơn này từ máy chủ, cho đơn cũ không có
/// trong danh sách của quầy (mở từ màn đối soát).
Future<void> showFetchedBookingDetail(
  BuildContext context,
  FrontDeskStore store,
  String bookingId,
) => _showDetail(
  context,
  store,
  bookingId,
  _FetchedDetail(store: store, bookingId: bookingId),
);

/// Rộng từ mức này thì chi tiết đơn mở ở khung bên phải. Cao hơn ngưỡng thanh bên:
/// dưới mức này nút nổi "Xem đơn mới" (giữa mép trên) đè lên tên khách ở đầu khung.
const panelFrom = 1000.0;

/// Màn hẹp: hộp giữa màn. Từ [panelFrom]: khung cao hết màn ở bên phải, sơ đồ và
/// danh sách vẫn thấy. Vẫn là một hộp thoại (bấm ra ngoài, nút lùi, `popUntil`).
Future<void> _showDetail(
  BuildContext context,
  FrontDeskStore store,
  String bookingId,
  Widget child,
) => showDialog<void>(
  context: context,
  // Lớp phủ rất nhạt để còn đọc được phía sau; `null` là mặc định.
  barrierColor: MediaQuery.sizeOf(context).width >= panelFrom
      ? Colors.black12
      : null,
  builder: (context) {
    final width = MediaQuery.sizeOf(context).width;
    final side = width >= panelFrom;
    const panelWidth = 420.0;
    // Hai kiểu chỉ khác tham số, cùng một cây: xoay máy không dựng lại nội dung.
    return SlideTransition(
      position: side && !MediaQuery.disableAnimationsOf(context)
          ? ModalRoute.of(context)!.animation!.drive(
              Tween(
                begin: const Offset(0.1, 0),
                end: Offset.zero,
              ).chain(CurveTween(curve: const Cubic(0.2, 0, 0, 1))),
            )
          : const AlwaysStoppedAnimation(Offset.zero),
      child: Dialog(
        alignment: side ? Alignment.centerRight : null,
        insetPadding: side
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: side
            ? const RoundedRectangleBorder(
                borderRadius: BorderRadius.horizontal(
                  left: Radius.circular(20),
                ),
              )
            : null,
        clipBehavior: side ? Clip.antiAlias : Clip.none,
        child: ConstrainedBox(
          constraints: side
              ? const BoxConstraints(
                  minWidth: panelWidth,
                  maxWidth: panelWidth,
                  minHeight: double.infinity,
                )
              : const BoxConstraints(maxWidth: 520),
          child: LayoutBuilder(
            builder: (context, box) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (side)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight / 2),
                    child: SingleChildScrollView(
                      child: _PendingInPanel(
                        store: store,
                        bookingId: bookingId,
                      ),
                    ),
                  ),
                Flexible(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  },
);

/// Khung bên phải che nút "Nhận đơn" của banner phía sau, nên đơn mới đầu tiên khác
/// đơn đang xem (đơn đang xem đã có nút riêng) được nhắc lại ngay trên đầu khung.
class _PendingInPanel extends StatefulWidget {
  const _PendingInPanel({required this.store, required this.bookingId});

  final FrontDeskStore store;
  final String bookingId;

  @override
  State<_PendingInPanel> createState() => _PendingInPanelState();
}

class _PendingInPanelState extends State<_PendingInPanel> {
  /// Đếm giây chờ trên banner; kho chỉ báo khi tải lại.
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (widget.store.newBookings.isNotEmpty) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    // Không `const`: mỗi nhịp phải vẽ lại giờ chờ.
    builder: (_, _) =>
        NewBookingBanner(store: widget.store, viewing: widget.bookingId),
  );
}

/// Giữ đơn nạp riêng trong [store] đúng bằng thời gian hộp này còn mở.
class _FetchedDetail extends StatefulWidget {
  const _FetchedDetail({required this.store, required this.bookingId});

  final FrontDeskStore store;
  final String bookingId;

  @override
  State<_FetchedDetail> createState() => _FetchedDetailState();
}

class _FetchedDetailState extends State<_FetchedDetail> {
  late final OpenedBooking _opened;

  @override
  void initState() {
    super.initState();
    _opened = widget.store.openBooking(widget.bookingId);
  }

  @override
  void dispose() {
    widget.store.closeBooking(_opened);
    super.dispose();
  }

  Widget _errorLine(String error) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        error,
        key: const ValueKey('booking-load-error'),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
      if (!_opened.notFound)
        TextButton(
          key: const ValueKey('booking-reload'),
          onPressed: _opened.loading
              ? null
              : () => widget.store.reloadOpened(_opened),
          child: const Text('Thử lại'),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final booking = _opened.booking;
      final error = _opened.notFound
          ? 'Không tìm thấy đơn này trên máy chủ.'
          : _opened.error;
      if (booking != null) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error != null)
              // Màn thấp, chữ to: dòng lỗi tự cuộn, chừa chỗ cho đơn bên dưới.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height / 3,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                  child: _errorLine('Đơn bên dưới có thể đã cũ. $error'),
                ),
              ),
            Flexible(
              child: _BookingDetail(store: widget.store, booking: booking),
            ),
          ],
        );
      }
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            if (error == null)
              const CircularProgressIndicator(
                key: ValueKey('booking-loading'),
                semanticsLabel: 'Đang tải đơn',
              )
            else
              _errorLine(error),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Đóng'),
            ),
          ],
        ),
      );
    },
  );
}

/// Có được xem giá và khoản thu không: có API và đúng vai trò.
bool _seesPayments(FrontDeskStore store) =>
    store.payments != null && canViewPayments(store.role?.call());

/// Mở "Giá và khoản thu" của [booking], theo bản mới nhất của đơn và quyền lúc bấm.
Future<void> _openPayments(
  BuildContext context,
  FrontDeskStore store,
  Booking booking,
) async {
  final api = store.payments;
  if (api == null || !_seesPayments(store)) return;
  final current = store.booking(booking.id) ?? booking;
  final role = store.role?.call();
  await showPayments(
    context,
    api,
    current.id,
    canRecord: canRecordPayments(role),
    canEditLockedPrice: canEditLockedPrice(role),
    cancelled: current.status == BookingStatus.cancelled,
    neverConfirmed:
        current.status == BookingStatus.cancelled &&
        current.confirmedAt == null,
    booking: current,
  );
}

/// Mọi phòng của đơn cùng giờ và cùng loại đặt: ghi một lần ở thẻ tóm tắt là đủ.
bool _sameSchedule(Booking booking) => booking.stays.every(
  (s) =>
      s.startsAt.isAtSameMomentAs(booking.stays.first.startsAt) &&
      s.endsAt.isAtSameMomentAs(booking.stays.first.endsAt) &&
      s.stayType == booking.stays.first.stayType,
);

/// Thẻ đầu chi tiết đơn: mã và kênh, giờ, thời lượng, loại đặt, phòng, giá đã báo.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.booking, required this.now});

  final Booking booking;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stays = booking.stays;
    final byType = <String, int>{};
    for (final s in stays) {
      byType.update(s.type.label, (n) => n + 1, ifAbsent: () => 1);
    }
    final rooms = byType.length == 1
        ? '${stays.length} phòng ${byType.keys.first}'
        : '${stays.length} phòng: '
              '${byType.entries.map((e) => '${e.value} ${e.key}').join(', ')}';
    return Container(
      key: const ValueKey('booking-summary'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text('${booking.code} · ${booking.channel}'),
          if (stays.isNotEmpty) ...[
            Text(_time(stays), style: theme.textTheme.titleMedium),
            Text(
              '${{for (final s in stays) s.stayType.label}.join(', ')} · $rooms',
            ),
          ],
          if (booking.quotedPriceVnd case final price?)
            MoneyRow('Giá đã báo khách', formatVnd(price), strong: true),
        ],
      ),
    );
  }

  String _time(List<Stay> stays) {
    final from = booking.firstStart;
    final to = stays
        .map((s) => s.endsAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final range = formatRange(from, to, now);
    return _sameSchedule(booking)
        ? '$range · ${formatDuration(to.difference(from))}'
        : '$range · giờ từng phòng khác nhau';
  }
}

enum _StepState { done, waiting, stopped }

/// Tạo → Xác nhận → Nhận phòng → Trả phòng. Chỉ ghi giờ máy chủ có trả; đơn huỷ, hết
/// hạn, không đến thì dừng ở đó và không ghi giờ (model không có).
class _BookingSteps extends StatelessWidget {
  const _BookingSteps({required this.booking, required this.now});

  final Booking booking;
  final DateTime now;

  /// Bước theo phòng. [time] chỉ dùng cho đơn một phòng: đơn nhiều phòng ghi số phòng,
  /// giờ của từng phòng ở phần dưới.
  (String, _StepState) _roomStep(
    String label,
    int done,
    int total,
    DateTime? time,
  ) {
    final state = done == total ? _StepState.done : _StepState.waiting;
    if (total > 1) return ('$label · $done/$total phòng', state);
    if (done == 0) return ('$label · chưa', state);
    return (
      time == null
          ? '$label · không rõ giờ'
          : '$label · ${formatMoment(time, now)}',
      state,
    );
  }

  List<(String, _StepState)> get _steps {
    final active = [
      for (final s in booking.stays)
        if (s.status != StayStatus.cancelled && s.status != StayStatus.noShow)
          s,
    ];
    final noShow = booking.stays
        .where((s) => s.status == StayStatus.noShow)
        .length;
    // Chuyển phòng tạo lượt mới: giờ khách tới nằm ở lượt cũ.
    final arrivals = [
      for (final s in [...active, ...booking.vacated]) ?s.checkedInAt,
    ]..sort();
    final confirmed = booking.confirmedAt;
    return [
      ('Tạo · ${formatMoment(booking.createdAt, now)}', _StepState.done),
      if (confirmed != null)
        ('Xác nhận · ${formatMoment(confirmed, now)}', _StepState.done)
      else if (booking.status == BookingStatus.confirmed)
        ('Xác nhận · không rõ giờ', _StepState.done)
      else if (booking.status == BookingStatus.held)
        ('Xác nhận · chưa', _StepState.waiting),
      if (booking.status == BookingStatus.cancelled)
        ('Đơn đã huỷ', _StepState.stopped)
      else if (booking.status == BookingStatus.expired)
        ('Đơn hết hạn', _StepState.stopped)
      else if (active.isEmpty)
        (noShow > 0 ? 'Đơn không đến' : 'Mọi phòng đã huỷ', _StepState.stopped)
      else ...[
        _roomStep(
          'Nhận phòng',
          active.where((s) => s.status != StayStatus.reserved).length,
          active.length,
          arrivals.firstOrNull,
        ),
        _roomStep(
          'Trả phòng',
          active.where((s) => s.status == StayStatus.checkedOut).length,
          active.length,
          active.first.checkedOutAt,
        ),
        if (noShow > 0) ('$noShow phòng không đến', _StepState.stopped),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Wrap(
      key: const ValueKey('booking-steps'),
      spacing: 12,
      runSpacing: 4,
      children: [
        for (final (label, state) in _steps)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Icon(
                switch (state) {
                  _StepState.done => Icons.check_circle,
                  _StepState.waiting => Icons.radio_button_unchecked,
                  _StepState.stopped => Icons.cancel,
                },
                size: 16,
                color: switch (state) {
                  _StepState.done => scheme.primary,
                  _StepState.waiting => scheme.outline,
                  _StepState.stopped => scheme.error,
                },
              ),
              Flexible(child: Text(label, style: theme.textTheme.bodySmall)),
            ],
          ),
      ],
    );
  }
}

/// Hỏi lại trước khi trả phòng, kèm số tiền của đơn nếu được xem. Số tiền chỉ để
/// nhìn: đang tải hay lỗi vẫn trả phòng được ngay. Trả về `true` khi đồng ý.
class _CheckOutDialog extends StatefulWidget {
  const _CheckOutDialog({
    required this.store,
    required this.booking,
    required this.stay,
  });

  final FrontDeskStore store;
  final Booking? booking;
  final Stay stay;

  @override
  State<_CheckOutDialog> createState() => _CheckOutDialogState();
}

class _CheckOutDialogState extends State<_CheckOutDialog> {
  late final bool _showMoney =
      widget.booking != null && _seesPayments(widget.store);
  BookingPayments? _data;
  bool _failed = false;
  int _sequence = 0;
  bool _collecting = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    if (_showMoney) unawaited(_load());
  }

  /// Bỏ số cũ khi tải lại: vừa thu tiền xong thì số cũ đã sai.
  Future<void> _load() async {
    final sequence = ++_sequence;
    BookingPayments? data;
    try {
      data = await widget.store.payments!.list(widget.booking!.id);
    } catch (_) {
      // Mọi lỗi như nhau: không có số để xem, trả phòng không bị chặn.
    }
    if (!mounted || sequence != _sequence) return;
    setState(() {
      _data = data;
      _failed = data == null;
    });
  }

  void _reload() {
    setState(() {
      _data = null;
      _failed = false;
    });
    unawaited(_load());
  }

  Future<void> _collect() async {
    if (_collecting) return;
    _collecting = true;
    await _openPayments(context, widget.store, widget.booking!);
    _collecting = false;
    if (mounted) _reload();
  }

  /// Bấm hai lần trong một khung hình không được đóng luôn hộp phía dưới.
  void _finish(bool ok) {
    if (_done) return;
    _done = true;
    Navigator.pop(context, ok);
  }

  List<Widget> _money(Booking booking) {
    final data = _data;
    if (data == null) {
      final text = _failed ? 'Chưa tải được' : 'Đang tải…';
      return [
        MoneyRow('Giá', text),
        MoneyRow('Đã thu', text),
        if (_failed)
          TextButton(
            key: const ValueKey('checkout-money-reload'),
            onPressed: _reload,
            child: const Text('Tải lại số tiền'),
          ),
      ];
    }
    final price = data.price;
    final refunded = data.payments
        .where((p) => p.kind == 'booking' && p.amountVnd < 0)
        .fold(0, (sum, p) => sum + p.amountVnd);
    final left = remainingToCollect(booking, data);
    return [
      MoneyRow('Giá', switch (price.guestTotalVnd) {
        final total? => formatVnd(total),
        null => 'Chưa biết',
      }),
      if (price.guestTotalVnd == null)
        if (price.listPriceVnd case final list?)
          MoneyRow('Giá thật (chưa trừ giảm)', formatVnd(list)),
      MoneyRow('Đã thu', formatVnd(data.collectedBookingVnd)),
      if (refunded != 0) MoneyRow('Đã trừ hoàn/sửa bớt', formatVnd(refunded)),
      if (data.collectedExtraVnd != 0)
        MoneyRow('Thu thêm (tính riêng)', formatVnd(data.collectedExtraVnd)),
      if (left.vnd case final vnd?) ...[
        MoneyRow(
          'Còn lại',
          formatVnd(vnd),
          valueKey: const ValueKey('checkout-remaining'),
          strong: true,
        ),
        Text(
          'Theo giá đã ghi${booking.stays.length > 1 ? ' của cả đơn' : ''}, '
          'chưa gồm giờ thêm, phụ thu.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
      if (left.why case final why?) Text(why),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final opened = widget.booking;
    return AlertDialog(
      scrollable: true,
      title: Text('Trả phòng ${widget.stay.roomCode}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          const Text('Thao tác này chưa có cách hoàn lại.'),
          if (_showMoney && opened != null) ...[
            const Divider(),
            ..._money(store.booking(opened.id) ?? opened),
            if (canRecordPayments(store.role?.call()))
              OutlinedButton(
                key: const ValueKey('checkout-collect'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(64, 48),
                ),
                onPressed: _collect,
                child: const Text('Thu tiền'),
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => _finish(false),
          child: const Text('Quay lại'),
        ),
        FilledButton(
          key: const ValueKey('confirm'),
          onPressed: () => _finish(true),
          child: const Text('Trả phòng'),
        ),
      ],
    );
  }
}

/// Một việc phụ trong menu "⋯".
class _Action {
  const _Action(
    this.id,
    this.label,
    this.run, {
    this.enabled = true,
    this.needsIdle = true,
  });

  /// Cũng là khoá của mục menu.
  final String id;
  final String label;
  final void Function(BuildContext context) run;
  final bool enabled;

  /// Không chạy khi quầy đang gửi thao tác khác.
  final bool needsIdle;
}

/// Menu việc phụ. Danh sách được tính lại cả lúc mở lẫn lúc chọn: trong khi
/// menu mở, đơn có thể đã tải lại và việc đó không còn được phép.
class _MoreMenu extends StatelessWidget {
  const _MoreMenu({
    super.key,
    required this.store,
    required this.tooltip,
    required this.actions,
  });

  final FrontDeskStore store;
  final String tooltip;
  final List<_Action> Function() actions;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: tooltip,
    icon: const Icon(Icons.more_horiz),
    itemBuilder: (_) => [
      for (final a in actions())
        PopupMenuItem<String>(
          key: ValueKey(a.id),
          value: a.id,
          enabled: a.enabled,
          child: Text(a.label),
        ),
    ],
    onSelected: (id) {
      final action = actions().where((a) => a.id == id).firstOrNull;
      if (action == null || (action.needsIdle && store.busy)) return;
      action.run(context);
    },
  );
}

class _BookingDetail extends StatelessWidget {
  const _BookingDetail({required this.store, required this.booking});

  final FrontDeskStore store;
  final Booking booking;

  /// Việc phụ của cả đơn. "Giá và khoản thu" là nút riêng, "Huỷ đơn" đứng cuối hộp.
  List<_Action> _menuActions(Booking booking) => [
    if (store.canMarkNonRefundable(booking))
      _Action(
        'toggle-non-refundable',
        booking.nonRefundable
            ? 'Bỏ đánh dấu không hoàn tiền'
            : 'Đánh dấu không hoàn tiền',
        enabled: !store.busy,
        (context) => _toggleNonRefundable(context, booking),
      ),
    if (store.canSetCancelledBy(booking))
      _Action(
        'edit-cancelled-by',
        booking.cancelledBy == null ? 'Ghi bên huỷ' : 'Sửa bên huỷ',
        enabled: !store.busy,
        (context) => _editCancelledBy(context, booking),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final statusText = switch (booking.status) {
      BookingStatus.held => 'Đang giữ chỗ, chờ xác nhận',
      BookingStatus.confirmed => null,
      BookingStatus.cancelled => switch (booking.cancelledBy) {
        CancelledBy.guest => 'Đã huỷ (khách huỷ)',
        CancelledBy.hotel => 'Đã huỷ (khách sạn huỷ)',
        null => 'Đã huỷ',
      },
      BookingStatus.expired => 'Hết hạn giữ chỗ',
    };
    final isNew = store.isNew(booking);
    final canConfirm = store.canConfirm(booking);
    // Cả hộp chỉ một nút chính: nhận/xác nhận đơn, không thì việc của lượt đầu
    // tiên đang chờ check-in hoặc trả phòng.
    final primaryStayId = isNew || canConfirm
        ? null
        : booking.stays
              .where(
                (s) => store.canCheckIn(s) || s.status == StayStatus.checkedIn,
              )
              .firstOrNull
              ?.id;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(booking.guestLabel, style: text.headlineSmall),
              ),
              if (_menuActions(booking).isNotEmpty)
                _MoreMenu(
                  key: const ValueKey('booking-menu'),
                  store: store,
                  tooltip: 'Việc khác của đơn',
                  actions: () => switch (store.booking(booking.id)) {
                    final current? => _menuActions(current),
                    null => const [],
                  },
                ),
              IconButton(
                tooltip: 'Đóng',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          _SummaryCard(booking: booking, now: store.now),
          const SizedBox(height: 8),
          if (booking.externalCode != null)
            Text('Mã của kênh: ${booking.externalCode}'),
          if (booking.checkinCode != null &&
              booking.status != BookingStatus.cancelled)
            Text(
              'Mã check-in: ${booking.checkinCode}',
              style: text.titleMedium,
            ),
          if (booking.nonRefundable)
            Text(
              booking.paysHotel
                  ? 'Không hoàn tiền: đã thu tiền thì huỷ hay không đến vẫn '
                        'tính doanh thu'
                  : 'Không hoàn tiền: huỷ hay không đến vẫn tính công nợ',
              key: const ValueKey('non-refundable'),
              style: text.titleSmall,
            ),
          if (statusText != null) Text(statusText, style: text.titleSmall),
          if (isNew || canConfirm) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: store.busy
                    ? null
                    : isNew
                    ? () => runDeskAction(
                        context,
                        () => store.acknowledge(booking),
                      )
                    : () => _confirmHold(context, booking),
                child: Text(isNew ? 'Nhận đơn' : 'Xác nhận đơn'),
              ),
            ),
          ],
          // Hiếm khi cùng lúc: đơn đang giữ mà còn chờ nhận.
          if (isNew && canConfirm)
            FilledButton.tonal(
              onPressed: store.busy
                  ? null
                  : () => _confirmHold(context, booking),
              child: const Text('Xác nhận đơn'),
            ),
          if (_seesPayments(store)) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              key: ValueKey('payments-${booking.id}'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
              onPressed: () => _openPayments(context, store, booking),
              child: const Text('Giá và khoản thu'),
            ),
          ],
          // Dưới nút chính: ô nhập không được đẩy "Nhận đơn" xuống.
          if (store.canAddExternalCode(booking))
            _AddExternalCode(store: store, booking: booking),
          const SizedBox(height: 12),
          _BookingSteps(booking: booking, now: store.now),
          for (final stay in booking.stays) ...[
            const Divider(height: 32),
            _StaySection(
              store: store,
              bookingId: booking.id,
              stay: stay,
              primary: stay.id == primaryStayId,
              showSchedule: !_sameSchedule(booking),
            ),
          ],
          if (store.canCancel(booking)) ...[
            const Divider(height: 32),
            OutlinedButton(
              key: const ValueKey('cancel-booking'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
                minimumSize: const Size(64, 48),
              ),
              onPressed: store.busy ? null : () => _cancel(context, booking),
              child: const Text('Huỷ đơn'),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmHold(BuildContext context, Booking booking) async {
    // Theo danh sách kênh đang bật trên máy chủ. Chưa biết (chưa tải được, kênh đã tắt)
    // thì vẫn hiện ô mã: máy chủ từ chối mã của kênh không cấp mã.
    final hasExternalCode = store.channelHasExternalCode(booking);
    final String? externalCode;
    if (hasExternalCode == false) {
      final ok = await confirmAction(
        context,
        title: 'Xác nhận đơn?',
        body: 'Kênh ${booking.channel} không cấp mã đơn.',
        action: 'Xác nhận',
      );
      externalCode = ok ? '' : null;
    } else {
      externalCode = await showDialog<String>(
        context: context,
        builder: (_) => _ConfirmHoldDialog(
          helperText: hasExternalCode == true
              ? 'Mã đơn kênh ${booking.channel} cấp'
              : 'Chỉ nhập nếu kênh có cấp mã đơn',
        ),
      );
    }
    if (externalCode case final code? when context.mounted) {
      await runDeskAction(
        context,
        () => store.confirm(booking, externalCode: code),
      );
    }
  }

  Future<void> _toggleNonRefundable(
    BuildContext context,
    Booking booking,
  ) async {
    final mark = !booking.nonRefundable;
    final ok = await confirmAction(
      context,
      title: mark
          ? 'Đơn ${booking.code} không hoàn tiền?'
          : 'Bỏ đánh dấu không hoàn tiền của đơn ${booking.code}?',
      body: mark
          ? booking.paysHotel
                ? 'Đơn ${booking.channel} đã thu tiền thì khách huỷ hay không '
                      'đến vẫn tính doanh thu; chưa thu thì không tính. '
                      'Có ghi nhật ký.'
                : 'Theo đơn kênh ${booking.channel}: khách huỷ hay không đến '
                      'vẫn tính công nợ đối soát. Có ghi nhật ký.'
          : 'Khách huỷ hay không đến sẽ đối soát như đơn thường. Có ghi nhật ký.',
      action: mark ? 'Đánh dấu' : 'Bỏ đánh dấu',
    );
    if (!ok || !context.mounted) return;
    await _runEndedPeriod(
      context,
      (confirm) =>
          store.setNonRefundable(booking, mark, confirmEndedPeriod: confirm),
    );
  }

  Future<void> _editCancelledBy(BuildContext context, Booking booking) async {
    final by = await _askCancelledBy(
      context,
      title: 'Ai huỷ đơn ${booking.code}?',
      body: _cancelledByHint,
    );
    if (by == null || by == booking.cancelledBy || !context.mounted) return;
    await _runEndedPeriod(
      context,
      (confirm) =>
          store.setCancelledBy(booking, by, confirmEndedPeriod: confirm),
    );
  }

  /// Chạy [action]; đơn thuộc kỳ đối soát đã qua thì hỏi lại rồi gửi kèm xác nhận.
  /// Hộp chi tiết có thể đã đóng khi đang hỏi: màn đối soát chờ hết chuỗi này
  /// ([FrontDeskStore.whenIdle]) mới tải lại số.
  Future<void> _runEndedPeriod(
    BuildContext context,
    Future<void> Function(bool confirmEndedPeriod) action,
  ) => store.untilDone(() => _askEndedPeriod(context, action));

  Future<void> _askEndedPeriod(
    BuildContext context,
    Future<void> Function(bool confirmEndedPeriod) action,
  ) async {
    final navigator = Navigator.of(context);
    try {
      await action(false);
    } on FrontDeskException catch (error) {
      if (error.errorCode != settlementPeriodEnded) {
        return showDeskError(navigator, error.message);
      }
      if (!navigator.mounted) return;
      final proceed = await confirmEndedPeriod(
        navigator.context,
        error.message,
      );
      if (!proceed || !navigator.mounted) return;
      await runDeskAction(navigator.context, () => action(true));
    }
  }

  static const _cancelledByHint =
      'Khách sạn huỷ thì kênh không còn nợ tiền đơn này, kể cả đơn không hoàn '
      'tiền (còn giữ tiền khách thì cần xem lại). Có ghi nhật ký.';

  Future<void> _cancel(BuildContext context, Booking booking) async {
    if (store.asksCancelledBy(booking)) {
      final by = await _askCancelledBy(
        context,
        title: 'Huỷ đơn ${booking.code}: ai huỷ?',
        body:
            'Mọi phòng của đơn được nhả ra. Không hoàn lại được.\n\n'
            '$_cancelledByHint',
      );
      if (by == null || !context.mounted) return;
      await _runEndedPeriod(
        context,
        (confirm) => store.cancel(booking, by: by, confirmEndedPeriod: confirm),
      );
      return;
    }
    final ok = await confirmAction(
      context,
      title: 'Huỷ đơn ${booking.code}?',
      body: 'Mọi phòng của đơn được nhả ra. Không hoàn lại được.',
      action: 'Huỷ đơn',
    );
    if (!ok || !context.mounted) return;
    await runDeskAction(context, () => store.cancel(booking));
  }
}

/// Hỏi bên huỷ đơn; `null` nếu quay lại.
Future<CancelledBy?> _askCancelledBy(
  BuildContext context, {
  required String title,
  required String body,
}) => showDialog<CancelledBy>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: Text(title),
    content: Text(body),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Quay lại'),
      ),
      FilledButton.tonal(
        key: const ValueKey('cancelled-by-hotel'),
        onPressed: () => Navigator.pop(context, CancelledBy.hotel),
        child: const Text('Khách sạn huỷ'),
      ),
      FilledButton(
        key: const ValueKey('cancelled-by-guest'),
        onPressed: () => Navigator.pop(context, CancelledBy.guest),
        child: const Text('Khách huỷ'),
      ),
    ],
  ),
);

/// Đơn đã xác nhận mà quên nhập mã của kênh: nhập bổ sung. Lưu rồi thì không sửa được.
class _AddExternalCode extends StatefulWidget {
  const _AddExternalCode({required this.store, required this.booking});

  final FrontDeskStore store;
  final Booking booking;

  @override
  State<_AddExternalCode> createState() => _AddExternalCodeState();
}

class _AddExternalCodeState extends State<_AddExternalCode> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final code = _code.text.trim();
    if (code.isEmpty) return;
    final booking = widget.booking;
    final ok = await confirmAction(
      context,
      title: 'Lưu mã $code?',
      body:
          'Mã đơn kênh ${booking.channel} cho đơn ${booking.code}. '
          'Lưu rồi thì không sửa được.',
      action: 'Lưu mã',
    );
    if (!ok || !mounted) return;
    await runDeskAction(
      context,
      () => widget.store.addExternalCode(booking, code),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 8,
      children: [
        TextField(
          key: const ValueKey('add-external-code'),
          controller: _code,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: 'Mã đơn của kênh',
            helperText: 'Đơn chưa có mã kênh ${widget.booking.channel} cấp',
            helperMaxLines: 3,
          ),
        ),
        ListenableBuilder(
          listenable: _code,
          builder: (context, _) => FilledButton(
            key: const ValueKey('add-external-code-save'),
            onPressed: widget.store.busy || _code.text.trim().isEmpty
                ? null
                : _save,
            child: const Text('Bổ sung mã'),
          ),
        ),
      ],
    ),
  );
}

/// Trả về mã đơn của kênh (có thể rỗng), `null` nếu quay lại.
class _ConfirmHoldDialog extends StatefulWidget {
  const _ConfirmHoldDialog({required this.helperText});

  final String helperText;

  @override
  State<_ConfirmHoldDialog> createState() => _ConfirmHoldDialogState();
}

class _ConfirmHoldDialogState extends State<_ConfirmHoldDialog> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Xác nhận đơn?'),
    content: TextField(
      key: const ValueKey('external-code'),
      controller: _code,
      autocorrect: false,
      decoration: InputDecoration(
        labelText: 'Mã đơn của kênh (không bắt buộc)',
        helperText: widget.helperText,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Quay lại'),
      ),
      FilledButton(
        key: const ValueKey('confirm'),
        onPressed: () => Navigator.pop(context, _code.text),
        child: const Text('Xác nhận'),
      ),
    ],
  );
}

class _StaySection extends StatelessWidget {
  const _StaySection({
    required this.store,
    required this.bookingId,
    required this.stay,
    this.primary = false,
    this.showSchedule = false,
  });

  final FrontDeskStore store;
  final String bookingId;
  final Stay stay;

  /// Nút check-in/trả phòng của lượt này là nút chính của hộp.
  final bool primary;

  /// Ghi loại đặt và giờ của lượt: chỉ khi các phòng khác nhau, nếu không thì thẻ tóm
  /// tắt đã ghi.
  final bool showSchedule;

  /// Việc phụ của lượt ở.
  List<_Action> get _menuActions => [
    if (store.stayGuests case final api?
        when stay.status != StayStatus.cancelled &&
            stay.status != StayStatus.noShow)
      _Action(
        'stay-guests-${stay.id}',
        'Hồ sơ lưu trú',
        needsIdle: false,
        (context) => showStayGuests(
          context,
          api,
          stay.id,
          stay.roomCode == null ? stay.type.label : 'Phòng ${stay.roomCode}',
          canDelete: store.canDeleteStayGuests,
          checkedOut: stay.status == StayStatus.checkedOut,
        ),
      ),
    if (store.canAssign(stay))
      _Action(
        'assign-${stay.id}',
        stay.roomCode == null ? 'Xếp phòng' : 'Đổi phòng',
        enabled: !store.busy,
        (context) => _pickRoom(context, PickPurpose.assign),
      ),
    if (store.canExtend(stay))
      _Action('extend-${stay.id}', 'Thêm giờ', enabled: !store.busy, _extend),
    if (store.canAmend(stay))
      _Action(
        'amend-${stay.id}',
        'Sửa giờ',
        enabled: !store.busy,
        (context) => showDialog<void>(
          context: context,
          builder: (_) => _AmendStayDialog(store: store, stay: stay),
        ),
      ),
    if (stay.status == StayStatus.checkedIn)
      _Action(
        'move-${stay.id}',
        'Chuyển phòng',
        enabled: !store.busy && !stay.isOverdue(store.now),
        _move,
      ),
    if (store.canMarkNoShow(stay))
      _Action(
        'no-show-${stay.id}',
        'Không đến',
        enabled: !store.busy,
        (context) => _confirm(
          context,
          title: 'Khách không đến?',
          body:
              'Phòng được nhả để bán tiếp. '
              'Nếu khách đến muộn vẫn check-in được khi còn phòng.',
          action: 'Không đến',
          run: () => store.markNoShow(stay),
        ),
      ),
  ];

  /// Lượt này theo dữ liệu mới nhất; `null` nếu không còn.
  _StaySection? get _current {
    final current = store
        .booking(bookingId)
        ?.stays
        .where((s) => s.id == stay.id)
        .firstOrNull;
    return current == null
        ? null
        : _StaySection(store: store, bookingId: bookingId, stay: current);
  }

  Widget _stageButton(String label, VoidCallback? onPressed) => primary
      ? FilledButton(onPressed: onPressed, child: Text(label))
      : FilledButton.tonal(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
          onPressed: onPressed,
          child: Text(label),
        );

  String get _statusText {
    final now = store.now;
    return switch (stay.status) {
      StayStatus.reserved when now.isAfter(stay.startsAt) =>
        'Trễ ${formatDuration(now.difference(stay.startsAt))}',
      StayStatus.reserved => 'Chưa đến',
      StayStatus.checkedIn when stay.isOverdue(now) =>
        'Quá giờ ${formatDuration(now.difference(stay.endsAt))}',
      StayStatus.checkedIn =>
        'Đang ở, vào lúc ${formatMoment(stay.checkedInAt!, now)}',
      StayStatus.checkedOut =>
        'Đã trả phòng lúc ${formatMoment(stay.checkedOutAt!, now)}',
      StayStatus.noShow => 'Khách không đến',
      StayStatus.cancelled => 'Đã huỷ',
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(
          stay.roomCode == null
              ? '${stay.type.label} · chưa xếp phòng'
              : 'Phòng ${stay.roomCode} · đặt hạng ${stay.type.label}',
          style: text.titleMedium,
        ),
        if (showSchedule)
          Text(
            '${stay.stayType.label} · '
            '${formatRange(stay.startsAt, stay.endsAt, store.now)}',
          ),
        Text(
          _statusText,
          style: stay.isOverdue(store.now)
              ? TextStyle(color: scheme.error, fontWeight: FontWeight.w600)
              : null,
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (store.canCheckIn(stay))
                    _stageButton(
                      'Check-in',
                      store.busy
                          ? null
                          : () => _pickRoom(context, PickPurpose.checkIn),
                    ),
                  if (store.canCompleteMissedStay(stay))
                    FilledButton.tonal(
                      key: ValueKey('stayed-${stay.id}'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(64, 48),
                      ),
                      onPressed: store.busy
                          ? null
                          : () => showDialog<void>(
                              context: context,
                              builder: (_) =>
                                  _CompleteStayDialog(store: store, stay: stay),
                            ),
                      child: const Text('Khách đã ở xong'),
                    ),
                  if (stay.status == StayStatus.checkedIn)
                    _stageButton(
                      'Trả phòng',
                      store.busy ? null : () => _checkOut(context),
                    ),
                ],
              ),
            ),
            if (_menuActions.isNotEmpty)
              _MoreMenu(
                key: ValueKey('stay-menu-${stay.id}'),
                store: store,
                tooltip: stay.roomCode == null
                    ? 'Việc khác của lượt ở'
                    : 'Việc khác của phòng ${stay.roomCode}',
                actions: () => _current?._menuActions ?? const [],
              ),
          ],
        ),
        if (stay.isOverdue(store.now))
          Text(_overdueMoveHint, key: ValueKey('move-overdue-${stay.id}')),
      ],
    );
  }

  Future<void> _checkOut(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _CheckOutDialog(
        store: store,
        booking: store.booking(bookingId),
        stay: stay,
      ),
    );
    if (ok != true || !context.mounted) return;
    await runDeskAction(context, () async {
      final navigator = Navigator.of(context);
      if (await store.checkOut(stay)) {
        await showRushCleaning(navigator, stay.roomCode);
      }
    });
  }

  /// Máy chủ không cho chuyển phòng khi khách quá giờ: phải dời giờ ra trước.
  String get _overdueMoveHint {
    final actions = [
      if (store.canExtend(stay)) '"Thêm giờ"',
      if (store.canAmend(stay)) '"Sửa giờ"',
    ].join(' hoặc ');
    return 'Muốn chuyển phòng thì bấm $actions để dời giờ ra trước.';
  }

  /// Hộp chi tiết có thể chưa vẽ lại từ lúc khách quá giờ, nên xét lại khi bấm.
  Future<void> _move(BuildContext context) => stay.isOverdue(store.now)
      ? showDeskError(Navigator.of(context), _overdueMoveHint)
      : _pickRoom(context, PickPurpose.move);

  Future<void> _extend(BuildContext context) {
    // Chốt giờ ra mới lúc mở hộp thoại, đúng giờ lễ tân nhìn thấy.
    final end = store.extensionEnd(stay);
    final hours = end.difference(stay.endsAt).inHours;
    return _confirm(
      context,
      title: 'Thêm $hours giờ cho phòng ${stay.roomCode}?',
      body: 'Giờ ra mới: ${formatMoment(end, store.now)}.',
      action: 'Thêm giờ',
      run: () => store.extend(stay, end),
    );
  }

  Future<void> _pickRoom(BuildContext context, PickPurpose purpose) async {
    final room = await showDialog<Room>(
      context: context,
      builder: (_) => RoomPicker(store: store, stay: stay, purpose: purpose),
    );
    if (room == null || !context.mounted) return;
    await runDeskAction(
      context,
      () => switch (purpose) {
        PickPurpose.checkIn => store.checkIn(stay, room),
        PickPurpose.assign => store.assignRoom(stay, room),
        PickPurpose.move => store.moveRoom(stay, room),
      },
    );
  }

  Future<void> _confirm(
    BuildContext context, {
    required String title,
    required String body,
    required String action,
    required Future<void> Function() run,
  }) async {
    final ok = await confirmAction(
      context,
      title: title,
      body: body,
      action: action,
    );
    if (!ok || !context.mounted) return;
    await runDeskAction(context, run);
  }
}

/// "Khách đã ở xong" (câu 98: A, mục 8): chọn phòng khách đã ở, ghi lý do. Giờ vào/ra
/// lấy theo đơn. Lỗi hiện ngay trong hộp để không mất lý do đã gõ.
class _CompleteStayDialog extends StatefulWidget {
  const _CompleteStayDialog({required this.store, required this.stay});

  final FrontDeskStore store;
  final Stay stay;

  @override
  State<_CompleteStayDialog> createState() => _CompleteStayDialogState();
}

class _CompleteStayDialogState extends State<_CompleteStayDialog> {
  final _reason = TextEditingController();
  late final List<Room> _rooms = widget.store.roomsForStayed(widget.stay);
  late Room? _selected = _rooms
      .where((r) => r.id == widget.stay.roomId)
      .firstOrNull;
  String? _error;
  bool _busy = false;

  /// Lần gửi trước chưa rõ kết quả: khoá nút, lễ tân đóng hộp xem lại đơn.
  bool _outcomeUnknown = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save({bool confirmEndedPeriod = false}) async {
    final room = _selected;
    if (_busy || room == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? endedPeriod;
    try {
      await widget.store.completeMissedStay(
        widget.stay,
        room,
        reason: _reason.text,
        confirmEndedPeriod: confirmEndedPeriod,
      );
      if (mounted) Navigator.pop(context);
    } on FrontDeskException catch (error) {
      if (error.errorCode == settlementPeriodEnded && !confirmEndedPeriod) {
        endedPeriod = error.message;
      } else if (mounted) {
        setState(() {
          _outcomeUnknown = error.outcomeUnknown;
          _error = error.outcomeUnknown
              ? '${error.message} Đóng hộp này để xem lại đơn.'
              : error.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (endedPeriod == null || !mounted) return;
    if (await _askEndedPeriod(endedPeriod) && mounted) {
      await _save(confirmEndedPeriod: true);
    }
  }

  /// Tham số `confirmEndedPeriod` của [_save] che hàm cùng tên.
  Future<bool> _askEndedPeriod(String message) =>
      confirmEndedPeriod(context, message);

  Widget _chips(List<Room> rooms) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final room in rooms)
        ChoiceChip(
          key: ValueKey('stayed-room-${room.code}'),
          showCheckmark: false,
          label: Text(
            room.type == widget.stay.type
                ? room.code
                : '${room.code} ${room.type.label}',
          ),
          selected: _selected == room,
          onSelected: _busy ? null : (_) => setState(() => _selected = room),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final stay = widget.stay;
    final now = widget.store.now;
    final sameType = _rooms.where((r) => r.type == stay.type).toList();
    final otherType = _rooms.where((r) => r.type != stay.type).toList();
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Khách đã ở xong?'),
        content: SizedBox(
          width: 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Text(
                'Ghi là khách đã nhận và trả phòng đúng giờ của đơn: '
                '${formatRange(stay.startsAt, stay.endsAt, now)}. '
                'Đơn tính vào kỳ đối soát của giờ ra. Tiền đã ghi không đổi. '
                'Có ghi nhật ký, không hoàn lại được.',
              ),
              if (stay.roomCode != null && _selected == null)
                Text('Phòng ${stay.roomCode} đã xếp có lượt khác trùng giờ.'),
              Text('Phòng khách đã ở · hạng ${stay.type.label}'),
              if (sameType.isEmpty)
                const Text('Không có phòng cùng hạng trống trong giờ này')
              else
                _chips(sameType),
              if (otherType.isNotEmpty) ...[
                const Text('Khác hạng đã đặt'),
                _chips(otherType),
              ],
              TextField(
                key: const ValueKey('stayed-reason'),
                controller: _reason,
                enabled: !_busy,
                maxLength: FrontDeskStore.amendReasonMaxLength,
                // Máy chủ không nhận ký tự điều khiển, kể cả xuống dòng.
                inputFormatters: [
                  FilteringTextInputFormatter.deny(
                    RegExp(r'[\x00-\x1F\x7F-\x9F]'),
                  ),
                ],
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Lý do (bắt buộc)',
                  helperText:
                      'Ghi vào nhật ký. Không ghi tên, số điện thoại khách.',
                ),
              ),
              if (_error case final error?)
                Text(
                  error,
                  key: const ValueKey('stayed-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Đóng'),
          ),
          FilledButton(
            key: const ValueKey('stayed-save'),
            onPressed:
                _busy ||
                    _outcomeUnknown ||
                    _selected == null ||
                    _reason.text.trim().isEmpty
                ? null
                : _save,
            child: Text(
              _selected == null
                  ? 'Ghi đã ở xong'
                  : 'Ghi đã ở phòng ${_selected!.code}',
            ),
          ),
        ],
      ),
    );
  }
}

/// Sửa giờ vào/ra dự kiến của lượt đã chốt, bắt buộc lý do (mục 8 "Sửa lượt ở đã
/// chốt"). Lỗi hiện ngay trong hộp để không mất lý do đã gõ.
class _AmendStayDialog extends StatefulWidget {
  const _AmendStayDialog({required this.store, required this.stay});

  final FrontDeskStore store;

  /// Lượt lúc mở hộp: giờ so sánh để chỉ gửi giờ đã đổi.
  final Stay stay;

  @override
  State<_AmendStayDialog> createState() => _AmendStayDialogState();
}

class _AmendStayDialogState extends State<_AmendStayDialog> {
  final _reason = TextEditingController();
  late DateTime _start = widget.stay.startsAt;
  late DateTime _end = widget.stay.endsAt;
  String? _error;
  bool _busy = false;

  /// Lần gửi trước chưa rõ kết quả: máy chủ có thể đã sửa, giờ trong hộp này đã cũ.
  /// Khoá Lưu, lễ tân đóng hộp xem giờ đang có rồi mở lại.
  bool _outcomeUnknown = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  bool get _changed =>
      !_start.isAtSameMomentAs(widget.stay.startsAt) ||
      !_end.isAtSameMomentAs(widget.stay.endsAt);

  /// Bộ chọn chỉ tới phút: chọn lại đúng giờ cũ thì giữ nguyên giờ cũ (kể cả giây),
  /// để không thành "đã đổi".
  static DateTime _keep(DateTime original, DateTime picked) {
    final minute = DateTime.utc(
      original.year,
      original.month,
      original.day,
      original.hour,
      original.minute,
    );
    return picked.isAtSameMomentAs(minute) ? original : picked;
  }

  Future<void> _pickDate(
    DateTime value,
    DateTime original,
    ValueChanged<DateTime> set,
  ) async {
    final now = widget.store.now;
    final picked = await showDatePicker(
      // Bản dịch có sẵn gợi ý mm/dd/yyyy trong khi ô gõ tay đọc ngày trước.
      fieldHintText: 'ngày/tháng/năm',
      context: context,
      initialDate: value,
      firstDate: DateTime.utc(value.year - 1),
      lastDate: DateTime.utc(now.year + 2),
      currentDate: now,
    );
    if (picked == null || !mounted) return;
    final next = DateTime.utc(
      picked.year,
      picked.month,
      picked.day,
      value.hour,
      value.minute,
    );
    setState(() => set(_keep(original, next)));
  }

  Future<void> _pickTime(
    DateTime value,
    DateTime original,
    ValueChanged<DateTime> set,
  ) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(value),
    );
    if (picked == null || !mounted) return;
    final next = DateTime.utc(
      value.year,
      value.month,
      value.day,
      picked.hour,
      picked.minute,
    );
    setState(() => set(_keep(original, next)));
  }

  Future<void> _save({bool confirmEndedPeriod = false}) async {
    // Hai lần bấm trong cùng một khung hình: lần sau không được ghi đè lỗi hay mở
    // khoá nút khi lần đầu còn đang gửi.
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? endedPeriod;
    try {
      await widget.store.amendStay(
        widget.stay,
        reason: _reason.text,
        startsAt: _start,
        endsAt: _end,
        confirmEndedPeriod: confirmEndedPeriod,
      );
      if (mounted) Navigator.pop(context);
    } on FrontDeskException catch (error) {
      if (error.errorCode == settlementPeriodEnded && !confirmEndedPeriod) {
        endedPeriod = error.message;
      } else if (mounted) {
        setState(() {
          _outcomeUnknown = error.outcomeUnknown;
          _error = error.outcomeUnknown
              ? '${error.message} Đóng hộp này để xem giờ đang có.'
              : error.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (endedPeriod == null || !mounted) return;
    if (await _askEndedPeriod(endedPeriod) && mounted) {
      await _save(confirmEndedPeriod: true);
    }
  }

  Future<bool> _askEndedPeriod(String message) =>
      confirmEndedPeriod(context, message);

  Widget _moment(
    String label,
    String key,
    DateTime value,
    DateTime original,
    ValueChanged<DateTime> set,
  ) => Wrap(
    spacing: 8,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SizedBox(width: 64, child: Text(label)),
      OutlinedButton(
        key: ValueKey('amend-$key-date'),
        onPressed: _busy ? null : () => _pickDate(value, original, set),
        child: Text(
          '${value.day.toString().padLeft(2, '0')}/'
          '${value.month.toString().padLeft(2, '0')}/${value.year}',
        ),
      ),
      OutlinedButton(
        key: ValueKey('amend-$key-time'),
        onPressed: _busy ? null : () => _pickTime(value, original, set),
        child: Text(formatTime(value)),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final stay = widget.stay;
    final now = widget.store.now;
    return PopScope(
      // Đang gửi thì không cho đóng, để lỗi (nếu có) còn chỗ hiện.
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          stay.roomCode == null
              ? 'Sửa giờ lượt ${stay.type.label}'
              : 'Sửa giờ phòng ${stay.roomCode}',
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Text(
              'Đang ghi: ${formatRange(stay.startsAt, stay.endsAt, now)}. '
              'Chỉ sửa giờ vào/ra dự kiến; phòng, trạng thái và tiền không đổi. '
              'Lý do được ghi vào nhật ký.',
            ),
            if (stay.status == StayStatus.checkedIn)
              const Text('Khách đang ở: giờ ra mới phải sau bây giờ.'),
            _moment(
              'Giờ vào',
              'start',
              _start,
              stay.startsAt,
              (v) => _start = v,
            ),
            _moment('Giờ ra', 'end', _end, stay.endsAt, (v) => _end = v),
            TextField(
              key: const ValueKey('amend-reason'),
              controller: _reason,
              enabled: !_busy,
              maxLength: FrontDeskStore.amendReasonMaxLength,
              // Máy chủ không nhận ký tự điều khiển, kể cả xuống dòng.
              inputFormatters: [
                FilteringTextInputFormatter.deny(
                  RegExp(r'[\x00-\x1F\x7F-\x9F]'),
                ),
              ],
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Lý do sửa (bắt buộc)',
                helperText: 'Không ghi tên, số điện thoại khách.',
                helperMaxLines: 4,
              ),
            ),
            if (_error case final error?)
              Text(
                error,
                key: const ValueKey('amend-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Đóng'),
          ),
          FilledButton(
            key: const ValueKey('amend-save'),
            onPressed:
                _busy ||
                    _outcomeUnknown ||
                    !_changed ||
                    _reason.text.trim().isEmpty
                ? null
                : _save,
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
  }
}
