import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../domain/exceptions.dart';
import '../domain/models.dart';
import '../domain/stay_window.dart';
import '../ui/app_scope.dart';
import '../ui/format.dart';
import '../ui/info_banner.dart';
import '../ui/motion.dart';
import '../ui/room_photo.dart';
import '../ui/stay_picker_sheet.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'hotel_detail_screen.dart';

/// Sắp xếp nhanh trên máy. Máy chủ trả đủ khách sạn của khu vực, không phân trang.
enum _Sort {
  preset('Mặc định'),
  price('Giá thấp'),
  // Khoảng cách máy chủ tính từ tâm khu vực, không phải từ chỗ khách.
  near('Gần trung tâm');

  const _Sort(this.label);

  final String label;
}

/// Hết phòng luôn ở cuối, thiếu giá hoặc khoảng cách thì sau mục có; bằng nhau giữ
/// thứ tự máy chủ trả về.
List<HotelListing> _sorted(List<HotelListing> list, _Sort sort) {
  if (sort == _Sort.preset) return list;
  num key(HotelListing l) =>
      (sort == _Sort.price ? l.fromPrice : l.distanceKm) ?? double.infinity;
  final order = [for (var i = 0; i < list.length; i++) i]
    ..sort((a, b) {
      final soldA = list[a].roomsLeft == 0 ? 1 : 0;
      final soldB = list[b].roomsLeft == 0 ? 1 : 0;
      if (soldA != soldB) return soldA - soldB;
      final byKey = key(list[a]).compareTo(key(list[b]));
      return byKey != 0 ? byKey : a - b;
    });
  return [for (final i in order) list[i]];
}

const _chipPadding = EdgeInsets.symmetric(horizontal: 8);

/// Số giờ chọn nhanh ở thẻ tìm.
const _quickHours = [2, 3, 4];

/// Màn 1: tìm khách sạn theo khu vực chọn tay, loại ở và khung giờ.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late StayWindow _window;
  Area? _area;
  List<Area> _areas = const [];
  Future<List<HotelListing>>? _listings;
  BookingRules _rules = const BookingRules();
  bool _started = false;
  Listenable? _clockChanges;

  /// Khách đã tự chọn khung giờ; chưa thì [_window] là khung mặc định.
  bool _pickedWindow = false;
  Object? _areasError;
  bool _areasLoaded = false;

  /// Kéo tải lại khi lần trước chưa xong: chỉ lần sau cùng được dùng.
  int _areasSequence = 0;

  /// Giữ khi đổi khu vực, loại ở hay khung giờ.
  _Sort _sort = _Sort.preset;

  /// Đang mở bảng chọn hoặc màn khách sạn: bấm thêm không mở chồng.
  bool _busy = false;

  /// Kết quả đã tải gần nhất, giữ trên màn khi tải lại đúng khu vực và khung giờ đó.
  ({String areaId, StayWindow window, List<HotelListing> list})? _shown;

  /// Khách sạn đã hiện một lần: cuộn tới lại không chạy hiệu ứng lần nữa.
  final Set<String> _entered = {};

  /// Lần tìm gần nhất: hết khung đặt được trong hạn đặt trước.
  bool _closed = false;

  final _scroll = ScrollController();

  /// Phần đầu trang chứa thẻ tìm: cuộn qua hết thì ghim dòng tóm tắt.
  final _searchKey = GlobalKey();
  final _pinned = ValueNotifier(false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final s = AppScope.of(context);
    _window = defaultWindowFor(StayType.hour, s.clock());
    _clockChanges = s.clockChanges?..addListener(_onClockChanged);
    _scroll.addListener(_updatePinned);
    _loadAreas();
  }

  @override
  void dispose() {
    _clockChanges?.removeListener(_onClockChanged);
    _scroll.dispose();
    _pinned.dispose();
    super.dispose();
  }

  void _updatePinned() {
    final box = _searchKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !_scroll.hasClients) return;
    _pinned.value = _scroll.offset >= Space.l + box.size.height;
  }

  void _scrollToSearch() {
    if (reduceMotion(context)) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(0, duration: Motion.page, curve: Curves.easeOutCubic);
    }
  }

  /// Đồng hồ vừa chỉnh theo máy chủ: khung mặc định tính theo giờ sai thì tính lại.
  /// Khung khách đã chọn thì chỉ dời khi không còn đặt được.
  void _onClockChanged() {
    setState(() {
      if (!_pickedWindow) {
        _window = defaultWindowFor(
          _window.type,
          AppScope.of(context).clock(),
          rules: _rules,
        );
      }
      _reload();
    });
  }

  /// Khu vực và quy tắc đặt: cần có trước khi tìm được.
  Future<void> _loadAreas() async {
    final sequence = ++_areasSequence;
    final repo = AppScope.of(context).repository;
    // Không lấy được quy tắc thì dùng mặc định; lúc giữ chỗ máy chủ vẫn kiểm.
    repo.searchRules().then((rules) {
      if (mounted) setState(() => _rules = rules);
    }).ignore();
    try {
      final areas = await repo.areas();
      if (!mounted || sequence != _areasSequence) return;
      setState(() {
        _areas = areas;
        _areasLoaded = true;
        _area =
            areas.where((a) => a.id == _area?.id).firstOrNull ??
            areas.firstOrNull;
        _reload();
      });
    } catch (e) {
      if (mounted && sequence == _areasSequence) {
        setState(() => _areasError = e);
      }
    }
  }

  void _retryAreas() {
    setState(() => _areasError = null);
    _loadAreas();
  }

  void _reload() {
    final area = _area;
    if (area == null) return;
    if (_freshenWindow()) _notifyMoved();
    final now = AppScope.of(context).clock();
    _closed = !isBookableWindow(_window, now, rules: _rules);
    if (_closed) {
      // Hết giờ nhận trong hạn đặt trước: máy chủ sẽ từ chối, khỏi hỏi.
      _listings = Future.value(const []);
      _shown = null;
      return;
    }
    final window = _window;
    final future = AppScope.of(context).repository
        .searchHotels(areaId: area.id, window: window);
    _listings = future;
    future.then<void>(
      (list) {
        if (identical(future, _listings)) {
          _shown = (areaId: area.id, window: window, list: list);
        }
      },
      onError: (Object e) {
        if (identical(future, _listings) && !keepsShownData(e)) _shown = null;
      },
    );
  }

  /// App mở lâu thì giờ vào đã chọn trôi qua, máy chủ từ chối: dời giờ vào, giữ loại ở và
  /// số giờ. Trả `true` nếu đã đổi.
  bool _freshenWindow() {
    final old = _window;
    _window = refreshWindow(old, AppScope.of(context).clock(), rules: _rules);
    return _window != old;
  }

  void _notifyMoved() {
    final now = AppScope.of(context).clock();
    // Hết giờ đặt được: danh sách đã báo, không có khung mới để báo.
    if (!isBookableWindow(_window, now, rules: _rules)) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(windowMovedMessage(_window, now))));
  }

  /// Kéo để tải lại: thử lại khu vực nếu chưa có, không thì tìm lại khách sạn.
  Future<void> _refresh() async {
    if (_areasError != null || _area == null) {
      _retryAreas();
      return;
    }
    setState(_reload);
    try {
      await _listings;
    } catch (_) {
      // Lỗi đã hiện ở danh sách.
    }
  }

  void _setWindow(StayWindow w, {bool picked = false}) {
    setState(() {
      _pickedWindow = picked;
      _window = w;
      _reload();
    });
  }

  /// Chỉ chạy [action] khi không có bảng hay màn nào khác đang mở từ đây.
  Future<void> _exclusive(Future<void> Function() action) async {
    if (_busy) return;
    _busy = true;
    try {
      await action();
    } finally {
      _busy = false;
    }
  }

  Future<void> _pickArea() => _exclusive(_showAreaPicker);

  Future<void> _showAreaPicker() async {
    final picked = await showModalBottomSheet<Area>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      sheetAnimationStyle: sheetAnimation(context),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Chọn khu vực',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                'Bạn chọn tay, app không dùng vị trí của bạn.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              for (final a in _areas)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(a.name),
                  trailing: a.id == _area?.id ? const Icon(Icons.check) : null,
                  // Bấm hai lần không đóng luôn màn phía dưới.
                  onTap: () {
                    if (ModalRoute.of(context)?.isCurrent ?? true) {
                      Navigator.pop(context, a);
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _area = picked;
        _reload();
      });
    }
  }

  Future<void> _pickWindow() => _exclusive(_showWindowPicker);

  Future<void> _showWindowPicker() async {
    final services = AppScope.of(context);
    // Quy tắc rộng hơn mặc định chỉ biết sau khi đã tải danh sách khách sạn.
    try {
      // Mạng chậm thì mở ngay với quy tắc đang có.
      _rules = await services.repository.searchRules().timeout(
        const Duration(seconds: 2),
        onTimeout: () => _rules,
      );
    } on BookingException {
      // Giữ quy tắc đang có.
    }
    if (!mounted) return;
    // Khung giờ đổi thì danh sách đổi theo ngay, kể cả khi khách đóng ô chọn.
    var moved = false;
    setState(() {
      moved = _freshenWindow();
      if (moved) _reload();
    });
    final now = services.clock();
    final w = await showStayPicker(
      context,
      initial: _window,
      now: now,
      rules: _rules,
    );
    if (!mounted) return;
    if (w != null) {
      // Bấm "xong" mà không đổi gì thì vẫn là khung mặc định.
      _setWindow(w, picked: _pickedWindow || w != _window);
    } else if (moved) {
      // Báo sau khi đóng: lúc mở, ô chọn che mất.
      _notifyMoved();
    }
  }

  Future<void> _openHotel(HotelListing listing) =>
      _exclusive(() => _showHotel(listing));

  Future<void> _showHotel(HotelListing listing) async {
    setState(() {
      if (_freshenWindow()) _notifyMoved();
    });
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HotelDetailScreen(listing: listing, window: _window),
      ),
    );
    if (mounted) setState(_reload);
  }

  @override
  Widget build(BuildContext context) {
    final services = AppScope.of(context);
    final now = services.clock();
    final t = Theme.of(context);
    final c = t.colorScheme;

    final scrollView = RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              Space.xl,
              Space.l,
              Space.xl,
              Space.xxl,
            ),
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    key: _searchKey,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        appName,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: c.primary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Tìm phòng theo giờ',
                        style: t.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: Space.m),
                      _searchCard(now),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
                if (_areasError != null)
                  SliverToBoxAdapter(
                    child: ErrorState(error: _areasError, onRetry: _retryAreas),
                  )
                else
                  FutureBuilder<List<HotelListing>>(
                    future: _listings,
                    builder: _results,
                  ),
                if (services.repository.isSample)
                  SliverPadding(
                    padding: const EdgeInsets.only(top: 8),
                    sliver: SliverToBoxAdapter(
                      child: Text(
                        'Dữ liệu và giá trong bản này là mẫu, chưa phải thông '
                        'tin thật.',
                        style: TextStyle(
                          color: c.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  )
                else
                  const SliverToBoxAdapter(child: SizedBox(height: 8)),
              ],
            ),
          ),
        ],
      ),
    );

    return NotificationListener<ScrollMetricsNotification>(
      // Danh sách ngắn lại cũng đổi vị trí cuộn mà controller không báo.
      onNotification: (_) {
        _updatePinned();
        return false;
      },
      child: Stack(
        children: [
          scrollView,
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ValueListenableBuilder<bool>(
              valueListenable: _pinned,
              builder: (context, pinned, _) => AnimatedSwitcher(
                duration: motionDuration(context, Motion.state),
                child: pinned
                    // Thanh ghim đè lên danh sách nên chữ phóng có trần, như
                    // thanh tiêu đề của Material.
                    ? MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.34,
                        child: _SearchSummary(
                          text: [
                            ?_area?.name,
                            _window.type.label,
                            formatWindow(_window, now),
                          ].join(' · '),
                          onTap: _scrollToSearch,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Khu vực, loại ở và khung giờ trong một thẻ.
  Widget _searchCard(DateTime now) {
    final c = Theme.of(context).colorScheme;
    return Card(
      key: const Key('search-card'),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _SelectorRow(
            icon: Icons.place_outlined,
            label: 'Khu vực',
            value: _area?.name ?? '...',
            onTap: _areas.isEmpty ? null : _pickArea,
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(Space.s),
            child: ChoiceRow(
              tiles: [
                for (final type in StayType.values)
                  ChoiceTile(
                    title: type.label,
                    icon: switch (type) {
                      StayType.hour => Icons.timelapse,
                      StayType.night => Icons.nightlight_round,
                      StayType.day => Icons.wb_sunny,
                    },
                    iconColor: switch (type) {
                      StayType.hour => c.primary,
                      StayType.night => c.secondary,
                      StayType.day => c.tertiary,
                    },
                    subtitle: type.hint,
                    selected: _window.type == type,
                    onTap: () {
                      // Chạm lại loại đang chọn: giữ khung giờ khách đã chọn.
                      if (_window.type == type) return;
                      _setWindow(defaultWindowFor(type, now, rules: _rules));
                    },
                  ),
              ],
            ),
          ),
          const Divider(),
          _SelectorRow(
            icon: Icons.schedule,
            label: 'Khung giờ',
            value: formatWindow(_window, now),
            onTap: _pickWindow,
          ),
          if (_window.type == StayType.hour) _hourChips(),
        ],
      ),
    );
  }

  /// Đổi nhanh số giờ, giữ giờ vào. Kết quả của lần bấm trước bị bỏ qua ([_reload]).
  Widget _hourChips() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
      child: Align(
        alignment: Alignment.centerLeft,
        child: _ChipRow(
          key: const Key('quick-hours'),
          chips: [
            for (final h in _quickHours)
              if (h >= minHours && h <= _rules.maxHours)
                ChoiceChip(
                  // Không dấu tích: ba chip vừa một hàng, không đẩy kết quả xuống.
                  showCheckmark: false,
                  labelPadding: _chipPadding,
                  label: Text('$h giờ'),
                  selected: _window.hours == h,
                  onSelected: (_) {
                    // Chạm lại số giờ đang chọn: không tìm lại.
                    if (_window.hours == h) return;
                    _setWindow(
                      StayWindow(
                        type: StayType.hour,
                        start: _window.start,
                        end: _window.start.add(Duration(hours: h)),
                      ),
                      picked: true,
                    );
                  },
                ),
          ],
        ),
      ),
    );
  }

  /// Phần kết quả tìm, là một sliver để thẻ chỉ được dựng khi cuộn tới.
  Widget _results(
    BuildContext context,
    AsyncSnapshot<List<HotelListing>> snap,
  ) {
    final c = Theme.of(context).colorScheme;
    final noAreas = _areasLoaded && _areas.isEmpty;
    final loading = !noAreas && snap.connectionState != ConnectionState.done;
    final shown = _shown;
    // Kết quả cũ chỉ dùng được khi cùng khu vực và khung giờ: giá theo khung.
    final same =
        shown != null && shown.areaId == _area?.id && shown.window == _window;
    final failed = !loading && snap.hasError && keepsShownData(snap.error);
    final kept = same && (loading || failed) ? shown.list : null;
    if (loading && kept == null) {
      _entered.clear();
      return const SliverToBoxAdapter(child: HotelListSkeleton());
    }
    if (kept == null && snap.error is InvalidWindowException) {
      return SliverToBoxAdapter(
        child: _NoResult(
          message:
              'Không khách sạn nào trong khu vực nhận khung giờ này. '
              'Hãy chọn khung giờ khác.',
          action: 'Đổi khung giờ',
          onAction: _pickWindow,
          onChangeArea: _pickArea,
        ),
      );
    }
    if (kept == null && snap.hasError) {
      return SliverToBoxAdapter(
        child: ErrorState(error: snap.error, onRetry: () => setState(_reload)),
      );
    }
    final list = kept ?? snap.data ?? const <HotelListing>[];
    final stale = kept != null && failed;
    final notice = SliverToBoxAdapter(
      child: StaleNotice(onRetry: () => setState(_reload)),
    );
    if (list.isEmpty) {
      return SliverMainAxisGroup(
        slivers: [
          if (stale) notice,
          SliverToBoxAdapter(
            child: _NoResult(
              message: _closed
                  ? 'Hôm nay đã hết giờ nhận loại này. Hãy chọn loại ở khác.'
                  : 'Chưa có khách sạn nhận khung giờ này trong khu vực.',
              action: noAreas ? 'Tải lại' : 'Đổi khung giờ',
              onAction: noAreas ? _retryAreas : _pickWindow,
              onChangeArea: noAreas ? null : _pickArea,
            ),
          ),
        ],
      );
    }
    final hasDistance = list.any((l) => l.distanceKm != null);
    final sort = _sort == _Sort.near && !hasDistance ? _Sort.preset : _sort;
    final sorted = _sorted(list, sort);
    final count = '${list.length} khách sạn';
    final muted = TextStyle(color: c.onSurfaceVariant);
    return SliverMainAxisGroup(
      slivers: [
        if (stale) notice,
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: Space.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(switch (sort) {
                  _Sort.price => '$count · giá thấp xếp trước',
                  _Sort.near => '$count · gần trung tâm xếp trước',
                  // Máy chủ xếp còn phòng trước; chỉ dữ liệu mẫu theo khoảng cách.
                  _Sort.preset
                      when AppScope.of(context).repository.isSample &&
                          hasDistance =>
                    '$count · sắp theo khoảng cách',
                  _Sort.preset => '$count · còn phòng xếp trước',
                }, style: muted),
                // fromPrice là giá của trọn khung giờ (quoteVnd ở backend).
                if (list.any((l) => l.fromPrice != null))
                  Text('Giá cho cả khung giờ đã chọn', style: muted),
                if (list.length > 1) ...[
                  const SizedBox(height: Space.xs),
                  _ChipRow(
                    key: const Key('sort-chips'),
                    chips: [
                      for (final s in _Sort.values)
                        if (s != _Sort.near || hasDistance)
                          ChoiceChip(
                            showCheckmark: false,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            labelPadding: _chipPadding,
                            label: Text(s.label),
                            selected: s == sort,
                            onSelected: (_) => setState(() => _sort = s),
                          ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        SliverList.builder(
          itemCount: sorted.length,
          itemBuilder: (context, i) {
            final card = Padding(
              padding: const EdgeInsets.only(bottom: Space.m),
              child: FadeSlideIn(
                index: i,
                animate: _entered.add(sorted[i].hotel.id),
                child: _HotelCard(
                  listing: sorted[i],
                  // Chỉ hai thẻ đầu có chấm nhịp, để màn không nhiều chỗ động.
                  pulse: i < 2,
                  window: _window,
                  onTap: () => _openHotel(sorted[i]),
                ),
              ),
            );
            if (i > 0) return card;
            // Sau thẻ đầu: không đẩy khách sạn, khung xương hay báo lỗi xuống.
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                card,
                const Padding(
                  padding: EdgeInsets.only(bottom: Space.m),
                  child: InfoBanner(),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Một hàng chip; không đủ chỗ (màn hẹp, chữ to) thì vuốt ngang, không xuống dòng
/// đẩy kết quả khỏi màn đầu.
class _ChipRow extends StatelessWidget {
  const _ChipRow({super.key, required this.chips});

  final List<Widget> chips;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(spacing: Space.s, children: chips),
  );
}

/// Không có kết quả: nói lý do và luôn có nút đi tiếp.
class _NoResult extends StatelessWidget {
  const _NoResult({
    required this.message,
    required this.action,
    required this.onAction,
    this.onChangeArea,
  });

  final String message;
  final String action;
  final VoidCallback onAction;
  final VoidCallback? onChangeArea;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        EmptyState(icon: Icons.search_off, message: message),
        OutlinedButton(onPressed: onAction, child: Text(action)),
        if (onChangeArea != null) ...[
          const SizedBox(height: Space.s),
          TextButton(onPressed: onChangeArea, child: const Text('Đổi khu vực')),
        ],
      ],
    );
  }
}

class _SelectorRow extends StatelessWidget {
  const _SelectorRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.l,
          vertical: Space.s,
        ),
        child: Row(
          children: [
            Icon(icon, color: c.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
                  ),
                  Text(
                    value,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.expand_more, color: c.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// Dòng tóm tắt ghim trên đầu khi thẻ tìm đã cuộn khỏi màn; chạm để quay lên.
class _SearchSummary extends StatelessWidget {
  const _SearchSummary({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Material(
      key: const Key('search-summary'),
      color: c.surface,
      shape: Border(bottom: BorderSide(color: c.outlineVariant)),
      child: Semantics(
        button: true,
        hint: 'Quay lên thẻ tìm',
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.xl,
                vertical: Space.s,
              ),
              child: Row(
                children: [
                  Icon(Icons.search, size: 20, color: c.primary),
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: Text(
                      text,
                      // Ba dòng: chữ 2x trên máy 320 vẫn còn đủ giờ trả.
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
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

class _HotelCard extends StatelessWidget {
  const _HotelCard({
    required this.listing,
    required this.window,
    required this.onTap,
    this.pulse = false,
  });

  final bool pulse;
  final HotelListing listing;
  final StayWindow window;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final soldOut = listing.roomsLeft == 0;
    final hotel = listing.hotel;
    return Pressable(
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Chưa có ảnh từ backend: truyền imageUrl vào đây khi có.
              RoomPhoto(
                seed: hotel.name,
                heroTag: 'hotel-photo-${hotel.id}',
                dimmed: soldOut,
                badge: soldOut
                    ? const Pill('Hết phòng', tone: PillTone.muted)
                    : Pill(
                        'Còn ${listing.roomsLeft} phòng',
                        icon: Icons.king_bed_outlined,
                        leading: pulse
                            ? PulseDot(
                                color: listing.roomsLeft <= 2
                                    ? c.onTertiaryContainer
                                    : c.onSecondaryContainer,
                              )
                            : null,
                        tone: listing.roomsLeft <= 2
                            ? PillTone.accent
                            : PillTone.neutral,
                      ),
              ),
              Padding(
                padding: const EdgeInsets.all(Space.l),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(hotel.name, style: cardTitleStyle),
                    const SizedBox(height: Space.xs),
                    Text(
                      formatPlace(hotel.areaName, listing.distanceKm),
                      style: TextStyle(color: c.onSurfaceVariant),
                    ),
                    if (hotel.place.address case final address?)
                      Text(
                        address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                    const SizedBox(height: Space.m),
                    if (listing.fromPrice != null)
                      SamplePrice(
                        price: listing.fromPrice!,
                        prefix: 'Từ',
                        suffix: '/ ${formatUnit(window)}',
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
