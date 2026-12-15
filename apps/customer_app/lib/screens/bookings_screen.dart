import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import '../ui/app_scope.dart';
import '../ui/format.dart';
import '../ui/motion.dart';
import '../ui/widgets.dart';
import 'booking_detail_screen.dart';
import 'shell_screen.dart';

/// Màn 5a: Đơn của tôi, chia sắp tới / đã xong / đã huỷ.
class BookingsScreen extends StatefulWidget {
  const BookingsScreen({super.key});

  @override
  State<BookingsScreen> createState() => _BookingsScreenState();
}

class _BookingsScreenState extends State<BookingsScreen>
    with WidgetsBindingObserver {
  BookingBucket _bucket = BookingBucket.upcoming;
  List<Booking>? _bookings;
  Object? _error;
  StreamSubscription<void>? _sub;
  ValueNotifier<int>? _tab;
  bool _started = false;

  /// Chỉ nhận kết quả của lần tải mới nhất.
  int _loads = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  // Quầy đổi trạng thái đơn mà app không được báo: tải lại khi khách mở lại
  // tab này hoặc đưa app trở lại.
  void _onTab() {
    if (_tab?.value == ShellScreen.bookingsTab) _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final services = AppScope.of(context);
    _sub = services.repository.changes.listen((_) => _load());
    _tab = services.tabIndex..addListener(_onTab);
    _load();
  }

  Future<void> _load() async {
    final load = ++_loads;
    try {
      final list = await AppScope.of(context).repository.bookings();
      if (!mounted || load != _loads) return;
      setState(() {
        _bookings = list;
        _error = null;
      });
    } catch (e) {
      // Đã có danh sách cũ thì vẫn hiện: khách cần mã đơn khi mạng chập chờn.
      if (mounted && load == _loads) setState(() => _error = e);
    }
  }

  void _retry() {
    setState(() => _error = null);
    _load();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tab?.removeListener(_onTab);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = AppScope.of(context).clock();
    final t = Theme.of(context);
    final c = t.colorScheme;
    final all = _bookings;
    final shown =
        (all ?? const <Booking>[])
            .where((b) => b.bucket(now) == _bucket)
            .toList()
          ..sort(
            (a, b) => _bucket == BookingBucket.upcoming
                ? a.window.start.compareTo(b.window.start)
                : b.window.start.compareTo(a.window.start),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
          child: Text(
            'Đơn của tôi',
            style: t.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Text(
            deviceOnlyNotice,
            key: const Key('device-only-notice'),
            style: TextStyle(color: c.onSurfaceVariant, fontSize: 12),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: ChoiceRow(
            tiles: [
              for (final b in BookingBucket.values)
                ChoiceTile(
                  title: b.label,
                  selected: _bucket == b,
                  onTap: () => setState(() => _bucket = b),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (all != null && _error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                const Expanded(child: Text('Chưa cập nhật được danh sách.')),
                TextButton(onPressed: _retry, child: const Text('Thử lại')),
              ],
            ),
          ),
        Expanded(
          child: all == null && _error != null
              ? ErrorState(error: _error, onRetry: _retry)
              : all == null
              ? const Padding(
                  padding: EdgeInsets.symmetric(horizontal: Space.xl),
                  child: _BookingsSkeleton(),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: shown.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            SizedBox(
                              height: 260,
                              child: EmptyState(
                                icon: Icons.inbox_outlined,
                                message: switch (_bucket) {
                                  BookingBucket.upcoming =>
                                    'Chưa có đơn sắp tới.',
                                  BookingBucket.done =>
                                    'Chưa có đơn nào đã xong.',
                                  BookingBucket.cancelled =>
                                    'Chưa có đơn nào bị huỷ.',
                                },
                              ),
                            ),
                          ],
                        )
                      : ListView.separated(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(
                            Space.xl,
                            0,
                            Space.xl,
                            Space.xxl,
                          ),
                          itemCount: shown.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: Space.m),
                          itemBuilder: (context, i) {
                            final b = shown[i];
                            return FadeSlideIn(
                              index: i,
                              child: Pressable(
                                child: Card(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(18),
                                    onTap: () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) =>
                                            BookingDetailScreen(booking: b),
                                      ),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(Space.l),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  b.hotelName,
                                                  style: const TextStyle(
                                                    fontSize: 17,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                              ),
                                              if (b.isInProgress(now)) ...[
                                                const SizedBox(width: 8),
                                                const Pill(
                                                  'Đang ở',
                                                  tone: PillTone.accent,
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${b.roomType.name} · ${formatWindow(b.window, now)}',
                                            style: TextStyle(
                                              color: c.onSurfaceVariant,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            'Mã đơn ${b.code}',
                                            style: TextStyle(
                                              color: c.onSurfaceVariant,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
        ),
      ],
    );
  }
}

/// Đơn đang tải.
class _BookingsSkeleton extends StatelessWidget {
  const _BookingsSkeleton();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Đang tải đơn của tôi',
      excludeSemantics: true,
      child: Shimmer(
        child: Column(
          children: [
            for (var i = 0; i < 3; i++) ...[
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(Space.l),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(width: 180, height: 18),
                      SizedBox(height: Space.s),
                      SkeletonBox(),
                      SizedBox(height: Space.m),
                      SkeletonBox(width: 110),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: Space.m),
            ],
          ],
        ),
      ),
    );
  }
}
