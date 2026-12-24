import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/booking_repository.dart';
import '../domain/exceptions.dart';
import '../domain/models.dart';
import '../ui/app_scope.dart';
import '../ui/format.dart';
import '../ui/motion.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../widgets/hotel_call.dart';
import '../widgets/hotel_directions.dart';

/// Màn 5b: chi tiết đơn, mã to để đưa lễ tân, huỷ đơn.
class BookingDetailScreen extends StatefulWidget {
  const BookingDetailScreen({
    super.key,
    required this.booking,
    this.justBooked = false,
  });

  final Booking booking;
  final bool justBooked;

  @override
  State<BookingDetailScreen> createState() => _BookingDetailScreenState();
}

class _BookingDetailScreenState extends State<BookingDetailScreen>
    with WidgetsBindingObserver {
  late Booking _booking = widget.booking;
  bool _cancelling = false;

  /// Hộp hỏi lại đang mở: bấm đúp không mở hộp thứ hai.
  bool _asking = false;

  /// Đơn không còn trên máy chủ: không cho huỷ nữa.
  bool _gone = false;

  /// Lệnh huỷ không có câu trả lời chắc chắn và tải lại cũng lỗi.
  bool _cancelUnknown = false;

  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  /// Mở lại app: quầy có thể đã huỷ, nhận hay chuyển phòng.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _cancelling || _gone) return;
    unawaited(_refreshOnResume());
  }

  Future<void> _refreshOnResume() async {
    final shown = _booking;
    try {
      final list = await AppScope.of(context).repository.bookings();
      final latest = list.where((b) => b.id == shown.id).firstOrNull;
      // Khách vừa bấm huỷ trong lúc chờ: kết quả của lệnh huỷ mới hơn.
      if (!mounted || latest == null || _cancelling || _booking != shown) {
        return;
      }
      setState(() {
        _booking = latest;
        _cancelUnknown = false;
      });
    } on BookingException {
      // Không tải được thì giữ thông tin đang có.
    }
  }

  Future<void> _cancel() async {
    if (_asking) return;
    _asking = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        // Chữ to trên máy nhỏ: cuộn được, không mất câu "Không hoàn tác được".
        scrollable: true,
        title: const Text('Huỷ đơn này?'),
        content: Text(
          'Đơn ${_booking.code} sẽ bị huỷ và phòng được trả lại cho khách sạn. '
          'Không hoàn tác được.',
        ),
        actions: [
          TextButton(
            onPressed: () => popOnce(context, false),
            child: const Text('Giữ đơn'),
          ),
          TextButton(
            onPressed: () => popOnce(context, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Huỷ đơn'),
          ),
        ],
      ),
    );
    _asking = false;
    if (ok != true || !mounted) return;
    setState(() {
      _cancelling = true;
      _cancelUnknown = false;
    });
    final repo = AppScope.of(context).repository;
    try {
      final updated = await repo.cancelBooking(_booking.id);
      if (!mounted) return;
      setState(() => _booking = updated);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã huỷ đơn.')));
    } catch (e) {
      if (!mounted) return;
      if (outcomeUnknown(e)) {
        // Mất mạng hoặc 5xx (ví dụ proxy 504 sau khi máy chủ đã huỷ): không
        // biết đơn đã huỷ chưa, hỏi lại máy chủ thay vì hiện đơn còn hiệu lực.
        final loaded = await _refresh(repo, missingMeansGone: true);
        if (!mounted) return;
        if (!loaded) {
          // Tải lại cũng lỗi: ghi chú trên màn hình, không hiện thêm snackbar.
          setState(() => _cancelUnknown = true);
          // Ghi chú nằm gần đầu màn, nút huỷ ở cuối: cuộn lên để khách thấy.
          if (_scroll.hasClients) _scroll.jumpTo(0);
          return;
        }
        if (_gone) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _booking.isCancelled ? 'Đã huỷ đơn.' : errorMessage(e),
            ),
          ),
        );
        return;
      }
      // Máy chủ từ chối vì đơn đã đổi (quầy đã nhận khách...): hiện lại cho đúng.
      if (e is BookingNotCancellableException) {
        await _refresh(repo);
      } else if (e is BookingNotFoundException) {
        await _refresh(repo, missingMeansGone: true);
        // Đơn đã mất thì ghi chú trên màn hình là đủ, không hiện thêm snackbar.
        if (_gone) return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errorMessage(e))));
    } finally {
      // Khoá nút đến khi tải lại xong: bấm huỷ lần nữa giữa chừng thì kết quả
      // tải lại cũ có thể ghi đè trạng thái mới.
      if (mounted) setState(() => _cancelling = false);
    }
  }

  /// Tải lại đơn từ máy chủ. Trả về `false` nếu không tải được.
  Future<bool> _refresh(
    BookingRepository repo, {
    bool missingMeansGone = false,
  }) async {
    try {
      final list = await repo.bookings();
      final latest = list.where((b) => b.id == _booking.id).firstOrNull;
      if (!mounted) return true;
      if (latest != null) {
        setState(() => _booking = latest);
      } else if (missingMeansGone) {
        setState(() => _gone = true);
      }
      return true;
    } on BookingException {
      // Không tải được thì giữ thông tin đang có.
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = AppScope.of(context).clock();
    final t = Theme.of(context);
    final c = t.colorScheme;
    final b = _booking;
    final cancelled = b.isCancelled;
    final bucket = b.bucket(now);
    // Đơn huỷ, đã kết thúc hoặc không còn trên hệ thống thì không mời dùng mã.
    final codeUsable = !_gone && bucket == BookingBucket.upcoming;
    // Mã đã huỷ: nền xám, chữ phụ, gạch ngang (vẫn đọc được).
    final codeColor = cancelled ? c.onSurfaceVariant : c.onPrimaryContainer;
    // Số bước đã qua, chỉ theo trạng thái quầy ghi. Đơn huỷ, không đến, không
    // còn trên hệ thống hoặc đã qua giờ mà quầy chưa ghi thì không vẽ.
    final steps = cancelled || _gone
        ? null
        : switch (b.stayStatus) {
            StayStatus.reserved when bucket == BookingBucket.upcoming => 1,
            StayStatus.checkedIn => 2,
            StayStatus.checkedOut => 3,
            _ => null,
          };

    return Scaffold(
      appBar: AppBar(title: const Text('Chi tiết đơn')),
      body: SafeArea(
        top: false,
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          children: [
            if (widget.justBooked && !cancelled) ...[
              const SuccessBadge(),
              const SizedBox(height: Space.m),
              Text(
                'Đã xác nhận đặt phòng',
                textAlign: TextAlign.center,
                style: t.textTheme.titleMedium,
              ),
              const SizedBox(height: Space.l),
            ],
            FadeSlideIn(
              child: Card(
                color: cancelled
                    ? c.surfaceContainerHighest
                    : c.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Text(
                        'Mã check-in',
                        style: TextStyle(
                          color: codeColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          groupCode(b.checkinCode),
                          key: const Key('checkin-code'),
                          style: TextStyle(
                            fontSize: 64,
                            height: 1.15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 4,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: codeColor,
                            decoration: cancelled
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ),
                      const SizedBox(height: Space.m),
                      Divider(color: codeColor.withValues(alpha: 0.25)),
                      const SizedBox(height: Space.m),
                      Text(
                        'Mã đơn',
                        style: TextStyle(
                          color: codeColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          b.code,
                          key: const Key('booking-code'),
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 2,
                            color: codeColor,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        children: [
                          if (codeUsable)
                            _CopyButton(
                              label: 'Chép mã check-in',
                              value: b.checkinCode,
                              done: 'Đã chép mã check-in.',
                            ),
                          _CopyButton(
                            label: 'Chép mã đơn',
                            value: b.code,
                            done: 'Đã chép mã đơn.',
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (_cancelUnknown && !cancelled && !_gone)
              Text(
                'Chưa rõ đơn đã huỷ chưa do mạng hoặc máy chủ lỗi. '
                'Hãy xem lại trong Đơn của tôi hoặc bấm Huỷ đơn lần nữa.',
                key: const Key('cancel-unknown-notice'),
                textAlign: TextAlign.center,
                style: TextStyle(color: c.error),
              )
            else if (cancelled || codeUsable)
              Text(
                cancelled
                    ? 'Đơn đã huỷ, mã không còn dùng được.'
                    : 'Đưa mã check-in và mã đơn cho lễ tân khi đến.',
                textAlign: TextAlign.center,
                style: TextStyle(color: c.onSurfaceVariant),
              ),
            // Chỉ nhắc khi khách còn chờ nhận phòng.
            if (steps == 1) ...[
              const SizedBox(height: 8),
              Text(
                idCheckNote,
                textAlign: TextAlign.center,
                style: TextStyle(color: c.onSurfaceVariant),
              ),
            ],
            if (widget.justBooked && !cancelled) ...[
              const SizedBox(height: 8),
              Text(
                deviceOnlyNotice,
                textAlign: TextAlign.center,
                style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
              ),
            ],
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(b.hotelName, style: cardTitleStyle),
                        Pill(
                          b.label(now),
                          tone: switch (bucket) {
                            BookingBucket.upcoming => PillTone.neutral,
                            BookingBucket.done => PillTone.muted,
                            BookingBucket.cancelled => PillTone.danger,
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (b.areaName case final area?) InfoRow('Khu vực', area),
                    HotelDirections(b.place),
                    HotelCall(b.place),
                    InfoRow('Hạng phòng', b.roomType.name),
                    InfoRow('Khung giờ', formatWindow(b.window, now)),
                    if (b.nickname case final name?) InfoRow('Biệt danh', name),
                    const SizedBox(height: 6),
                    SamplePrice(
                      price: b.price,
                      // Quầy gia hạn thì khung giờ đổi mà giá chụp lúc đặt không đổi.
                      suffix: 'lúc đặt',
                      large: true,
                    ),
                  ],
                ),
              ),
            ),
            if (steps != null) ...[
              const SizedBox(height: Space.l),
              _StaySteps(done: steps),
            ],
            if (_gone) ...[
              const SizedBox(height: 16),
              Text(
                'Đơn này không còn trên hệ thống nên không huỷ được nữa. '
                'Hãy liên hệ khách sạn nếu cần hỗ trợ.',
                key: const Key('booking-gone-notice'),
                textAlign: TextAlign.center,
                style: TextStyle(color: c.error),
              ),
            ] else if (b.canCancel(now)) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _cancelling ? null : _cancel,
                style: OutlinedButton.styleFrom(foregroundColor: c.error),
                child: Text(_cancelling ? 'Đang huỷ...' : 'Huỷ đơn'),
              ),
              const SizedBox(height: 8),
              Text(
                cancelDeadlineNote(b.window),
                textAlign: TextAlign.center,
                style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CopyButton extends StatelessWidget {
  const _CopyButton({
    required this.label,
    required this.value,
    required this.done,
  });

  final String label;
  final String value;

  /// Câu báo sau khi chép.
  final String done;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () {
      Clipboard.setData(ClipboardData(text: value));
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(done)));
    },
    icon: const Icon(Icons.copy, size: 18),
    label: Text(label),
  );
}

/// Ba bước của lượt ở. [done] là số bước đã qua.
class _StaySteps extends StatelessWidget {
  const _StaySteps({required this.done});

  final int done;

  static const _labels = ['Đặt phòng', 'Nhận phòng', 'Trả phòng'];

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Row(
      key: const Key('stay-steps'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, label) in _labels.indexed)
          Expanded(
            child: Semantics(
              label: '$label: ${i < done ? 'đã xong' : 'chưa'}',
              excludeSemantics: true,
              child: Column(
                children: [
                  Icon(
                    i < done ? Icons.check_circle : Icons.circle_outlined,
                    size: 24,
                    color: i < done ? c.secondary : c.outline,
                  ),
                  const SizedBox(height: Space.xs),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: i < done ? FontWeight.w700 : FontWeight.w400,
                      color: i < done ? c.onSurface : c.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
