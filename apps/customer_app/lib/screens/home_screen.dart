import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../domain/exceptions.dart';
import '../domain/models.dart';
import '../domain/stay_window.dart';
import '../ui/app_scope.dart';
import '../ui/format.dart';
import '../ui/stay_picker_sheet.dart';
import '../ui/widgets.dart';
import 'hotel_detail_screen.dart';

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
  Object? _areasError;
  bool _areasLoaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final s = AppScope.of(context);
    _window = defaultWindowFor(StayType.hour, s.clock());
    _loadAreas();
  }

  /// Khu vực và quy tắc đặt: cần có trước khi tìm được.
  Future<void> _loadAreas() async {
    final repo = AppScope.of(context).repository;
    // Không lấy được quy tắc thì dùng mặc định; lúc giữ chỗ máy chủ vẫn kiểm.
    repo.searchRules().then((rules) {
      if (mounted) setState(() => _rules = rules);
    }).ignore();
    try {
      final areas = await repo.areas();
      if (!mounted) return;
      setState(() {
        _areas = areas;
        _areasLoaded = true;
        _area = areas.firstOrNull;
        _reload();
      });
    } catch (e) {
      if (mounted) setState(() => _areasError = e);
    }
  }

  void _retryAreas() {
    setState(() => _areasError = null);
    _loadAreas();
  }

  void _reload() {
    final area = _area;
    if (area == null) return;
    _freshenWindow();
    _listings = AppScope.of(
      context,
    ).repository.searchHotels(areaId: area.id, window: _window)..ignore();
  }

  /// App mở lâu thì giờ vào đã chọn trôi qua, máy chủ từ chối: lấy khung sớm
  /// nhất cùng loại ở.
  void _freshenWindow() {
    final now = AppScope.of(context).clock();
    if (!isBookableWindow(_window, now, rules: _rules)) {
      _window = defaultWindowFor(_window.type, now, rules: _rules);
    }
  }

  void _setWindow(StayWindow w) {
    setState(() {
      _window = w;
      _reload();
    });
  }

  Future<void> _pickArea() async {
    final picked = await showModalBottomSheet<Area>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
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
                  onTap: () => Navigator.pop(context, a),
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

  Future<void> _pickWindow() async {
    final services = AppScope.of(context);
    // Quy tắc rộng hơn mặc định chỉ biết sau khi đã tải danh sách khách sạn.
    try {
      _rules = await services.repository.searchRules();
    } on BookingException {
      // Giữ quy tắc đang có.
    }
    if (!mounted) return;
    // Khung giờ đổi thì danh sách đổi theo ngay, kể cả khi khách đóng ô chọn.
    final old = _window;
    setState(() {
      _freshenWindow();
      if (_window != old) _reload();
    });
    final now = services.clock();
    final w = await showStayPicker(
      context,
      initial: _window,
      now: now,
      rules: _rules,
    );
    if (w != null) _setWindow(w);
  }

  Future<void> _openHotel(HotelListing listing) async {
    setState(_freshenWindow);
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

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        Text(
          appName,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
            color: c.tertiary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Tìm phòng theo giờ',
          style: t.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 16),
        _SelectorCard(
          icon: Icons.place_outlined,
          label: 'Khu vực',
          value: _area?.name ?? '...',
          onTap: _areas.isEmpty ? null : _pickArea,
        ),
        const SizedBox(height: 12),
        ChoiceRow(
          tiles: [
            for (final type in StayType.values)
              ChoiceTile(
                title: type.label,
                subtitle: type.hint,
                selected: _window.type == type,
                onTap: () =>
                    _setWindow(defaultWindowFor(type, now, rules: _rules)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _SelectorCard(
          icon: Icons.schedule,
          label: 'Khung giờ',
          value: formatWindow(_window, now),
          onTap: _pickWindow,
        ),
        const SizedBox(height: 20),
        if (_areasError != null)
          ErrorState(error: _areasError, onRetry: _retryAreas)
        else
          FutureBuilder<List<HotelListing>>(
            future: _listings,
            builder: (context, snap) {
              final noAreas = _areasLoaded && _areas.isEmpty;
              if (!noAreas && snap.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snap.hasError) {
                return ErrorState(
                  error: snap.error,
                  onRetry: () => setState(_reload),
                );
              }
              final list = snap.data ?? const <HotelListing>[];
              if (list.isEmpty) {
                return const SizedBox(
                  height: 220,
                  child: EmptyState(
                    icon: Icons.search_off,
                    message:
                        'Chưa có khách sạn nhận khung giờ này trong khu vực.',
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    list.any((l) => l.distanceKm != null)
                        ? '${list.length} khách sạn · sắp theo khoảng cách'
                        : '${list.length} khách sạn · còn phòng xếp trước',
                    style: TextStyle(color: c.onSurfaceVariant),
                  ),
                  const SizedBox(height: 10),
                  for (final l in list) ...[
                    _HotelCard(
                      listing: l,
                      window: _window,
                      onTap: () => _openHotel(l),
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
              );
            },
          ),
        const SizedBox(height: 8),
        if (services.repository.isSample)
          Text(
            'Dữ liệu và giá trong bản này là mẫu, chưa phải thông tin thật.',
            style: TextStyle(color: c.onSurfaceVariant, fontSize: 12),
          ),
      ],
    );
  }
}

class _SelectorCard extends StatelessWidget {
  const _SelectorCard({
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
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
                      style: TextStyle(color: c.onSurfaceVariant, fontSize: 12),
                    ),
                    Text(
                      value,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.expand_more, color: c.onSurfaceVariant),
            ],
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
  });

  final HotelListing listing;
  final StayWindow window;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final soldOut = listing.roomsLeft == 0;
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Opacity(
          opacity: soldOut ? 0.6 : 1,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Monogram(listing.hotel.name),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            listing.hotel.name,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            formatPlace(
                              listing.hotel.areaName,
                              listing.distanceKm,
                            ),
                            style: TextStyle(color: c.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (listing.fromPrice != null)
                      SamplePrice(
                        price: listing.fromPrice!,
                        prefix: 'Từ',
                        suffix: '/ ${formatUnit(window)}',
                      ),
                    soldOut
                        ? const Pill('Hết phòng', tone: PillTone.muted)
                        : Pill(
                            'Còn ${listing.roomsLeft} phòng',
                            icon: Icons.king_bed_outlined,
                          ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
