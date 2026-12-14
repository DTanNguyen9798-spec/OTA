import 'package:material_ui/material_ui.dart';

import '../domain/exceptions.dart';
import '../domain/models.dart';
import '../domain/stay_window.dart';
import '../ui/app_scope.dart';
import '../ui/format.dart';
import '../ui/stay_picker_sheet.dart';
import '../ui/widgets.dart';
import 'hold_screen.dart';

/// Màn 2: chi tiết khách sạn, các hạng phòng và số phòng còn theo khung giờ.
class HotelDetailScreen extends StatefulWidget {
  const HotelDetailScreen({
    super.key,
    required this.listing,
    required this.window,
  });

  final HotelListing listing;
  final StayWindow window;

  @override
  State<HotelDetailScreen> createState() => _HotelDetailScreenState();
}

class _HotelDetailScreenState extends State<HotelDetailScreen> {
  late StayWindow _window = widget.window;
  late Future<List<RoomOffer>> _offers;
  bool _started = false;
  RoomType? _busy;

  Hotel get _hotel => widget.listing.hotel;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  void _load() {
    _offers = AppScope.of(
      context,
    ).repository.offers(hotelId: _hotel.id, window: _window)..ignore();
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _changeWindow() async {
    final now = AppScope.of(context).clock();
    final w = await showStayPicker(
      context,
      initial: _window,
      now: now,
      rules: _hotel.rules,
    );
    if (w == null || !mounted) return;
    setState(() {
      _window = w;
      _load();
    });
  }

  Future<void> _hold(RoomOffer offer) async {
    final s = AppScope.of(context);
    setState(() => _busy = offer.roomType);
    try {
      final hold = await s.repository.createHold(
        hotel: _hotel,
        roomType: offer.roomType,
        window: _window,
      );
      if (!mounted) {
        // Khách đã rời màn trong lúc chờ: trả phòng lại ngay.
        s.repository.releaseHold(hold.id).ignore();
        return;
      }
      setState(() => _busy = null);
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => HoldScreen(hold: hold)));
      if (mounted) setState(_load);
    } on SoldOutException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = null;
        _load();
      });
      _toast(e.message);
    } on InvalidWindowException catch (e) {
      if (!mounted) return;
      setState(() => _busy = null);
      _toast('${e.message} Hãy chọn lại khung giờ.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = null);
      _toast(errorMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = AppScope.of(context).clock();
    final t = Theme.of(context);
    final c = t.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Chi tiết')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
        children: [
          Row(
            children: [
              Monogram(_hotel.name, size: 64),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _hotel.name,
                      style: t.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      formatPlace(_hotel.areaName, widget.listing.distanceKm),
                      style: TextStyle(color: c.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Card(
            child: InkWell(
              onTap: _changeWindow,
              borderRadius: BorderRadius.circular(18),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(Icons.schedule, color: c.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${_window.type.label} · đổi',
                            style: TextStyle(
                              color: c.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                          Text(
                            formatWindow(_window, now),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.expand_more, color: c.onSurfaceVariant),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('Hạng phòng', style: t.textTheme.titleMedium),
          const SizedBox(height: 10),
          FutureBuilder<List<RoomOffer>>(
            future: _offers,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snap.hasError) {
                return ErrorState(
                  error: snap.error,
                  onRetry: () => setState(_load),
                );
              }
              final offers = snap.data ?? const <RoomOffer>[];
              if (offers.isEmpty) {
                return const EmptyState(
                  icon: Icons.king_bed_outlined,
                  message: 'Chưa có hạng phòng cho khung giờ này.',
                );
              }
              return Column(
                children: [
                  for (final o in offers) ...[
                    _OfferCard(
                      offer: o,
                      window: _window,
                      busy: _busy == o.roomType,
                      onHold: _busy == null ? () => _hold(o) : null,
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              );
            },
          ),
          Text(
            'Giữ chỗ trong ${holdDuration.inMinutes} phút. '
            '${AppScope.of(context).repository.isSample ? 'Giá là giá mẫu; ' : ''}'
            'Thanh toán, đặt cọc và phụ thu chưa có trong bản này.',
            style: TextStyle(color: c.onSurfaceVariant, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({
    required this.offer,
    required this.window,
    required this.busy,
    required this.onHold,
  });

  final RoomOffer offer;
  final StayWindow window;
  final bool busy;
  final VoidCallback? onHold;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final soldOut = offer.roomsLeft == 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    offer.roomType.name,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                soldOut
                    ? const Pill('Hết phòng', tone: PillTone.muted)
                    : Pill(
                        'Còn ${offer.roomsLeft} phòng',
                        icon: Icons.king_bed_outlined,
                      ),
              ],
            ),
            if (offer.description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                offer.description,
                style: TextStyle(color: c.onSurfaceVariant),
              ),
            ],
            if (offer.amenities.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 14,
                runSpacing: 8,
                children: [
                  for (final a in offer.amenities)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          amenityIcon(a),
                          size: 16,
                          color: c.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          amenityLabel(a),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ],
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            SamplePrice(
              price: offer.price,
              suffix: '/ ${formatUnit(window)}',
              large: true,
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: soldOut ? null : onHold,
              child: Text(
                soldOut
                    ? 'Hết phòng'
                    : busy
                    ? 'Đang giữ chỗ...'
                    : 'Giữ chỗ ${holdDuration.inMinutes} phút',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
