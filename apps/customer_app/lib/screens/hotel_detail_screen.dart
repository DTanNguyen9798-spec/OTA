import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/exceptions.dart';
import '../domain/models.dart';
import '../domain/stay_window.dart';
import '../ui/app_scope.dart';
import '../ui/format.dart';
import '../ui/motion.dart';
import '../ui/room_photo.dart';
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

  /// Tải lại số phòng. Giờ vào đã qua thì dời giờ trước (giữ loại ở và số giờ), không thì
  /// máy chủ từ chối mãi. Trả `true` nếu đã đổi khung giờ và đã báo.
  bool _reload() {
    final now = AppScope.of(context).clock();
    final fresh = refreshWindow(_window, now, rules: _hotel.rules);
    final moved =
        fresh != _window && isBookableWindow(fresh, now, rules: _hotel.rules);
    if (moved) {
      _window = fresh;
      _toast(windowMovedMessage(fresh, now));
    }
    _load();
    return moved;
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
    if (!mounted) return;
    // Đóng mà không chọn: chỉ tải lại khi khung đang hiện không còn đặt được.
    if (w == null &&
        isBookableWindow(
          _window,
          AppScope.of(context).clock(),
          rules: _hotel.rules,
        )) {
      return;
    }
    setState(() {
      if (w != null) _window = w;
      _reload();
    });
  }

  /// Kéo để tải lại số phòng còn.
  Future<void> _refresh() async {
    setState(_reload);
    try {
      await _offers;
    } catch (_) {
      // Lỗi đã hiện ở danh sách.
    }
  }

  Future<void> _hold(RoomOffer offer) async {
    HapticFeedback.lightImpact();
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
      var maybeBooked = false;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => HoldScreen(
            hold: hold,
            onMaybeBooked: (value) => maybeBooked = value,
          ),
        ),
      );
      // Rời màn giữ chỗ mà chưa xác nhận thì trả phòng. Trả xong mới tải lại: nếu
      // không, phòng cuối hiện "Hết phòng" vì chính chỗ khách vừa giữ.
      if (!maybeBooked) {
        try {
          await s.repository.releaseHold(hold.id);
        } catch (_) {
          // Không trả được thì máy chủ tự nhả khi hết hạn.
        }
      }
      if (!mounted) return;
      setState(() {
        _busy = null;
        _reload();
      });
    } on SoldOutException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = null;
        _load();
      });
      _toast(e.message);
    } on InvalidWindowException catch (e) {
      if (!mounted) return;
      var moved = false;
      setState(() {
        _busy = null;
        moved = _reload();
      });
      if (!moved) _toast('${e.message} Hãy chọn lại khung giờ.');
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
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(Space.xl, Space.xs, Space.xl, 32),
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              // Chưa có ảnh từ backend: truyền imageUrl vào đây khi có.
              child: RoomPhoto(
                seed: _hotel.name,
                icon: Icons.apartment_outlined,
                height: 168,
                heroTag: 'hotel-photo-${_hotel.id}',
              ),
            ),
            const SizedBox(height: Space.l),
            Text(
              _hotel.name,
              style: t.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: Space.xs),
            Text(
              formatPlace(_hotel.areaName, widget.listing.distanceKm),
              style: TextStyle(color: c.onSurfaceVariant),
            ),
            const SizedBox(height: Space.l),
            Pressable(
              child: Card(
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
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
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
              ),
            ),
            const SizedBox(height: Space.xl),
            Text('Hạng phòng', style: t.textTheme.titleMedium),
            const SizedBox(height: Space.m),
            FutureBuilder<List<RoomOffer>>(
              future: _offers,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const OfferListSkeleton();
                }
                if (snap.hasError) {
                  return ErrorState(
                    error: snap.error,
                    onRetry: () => setState(_reload),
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
                    for (var i = 0; i < offers.length; i++) ...[
                      FadeSlideIn(
                        index: i,
                        child: _OfferCard(
                          offer: offers[i],
                          window: _window,
                          busy: _busy == offers[i].roomType,
                          onHold: _busy == null ? () => _hold(offers[i]) : null,
                        ),
                      ),
                      const SizedBox(height: Space.m),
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
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RoomPhoto(
            seed: offer.roomType.name,
            imageUrl: offer.roomType.imageUrl,
            height: 120,
            dimmed: soldOut,
            badge: soldOut
                ? const Pill('Hết phòng', tone: PillTone.muted)
                : Pill(
                    'Còn ${offer.roomsLeft} phòng',
                    icon: Icons.king_bed_outlined,
                    tone: offer.roomsLeft <= 2
                        ? PillTone.accent
                        : PillTone.neutral,
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(Space.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  offer.roomType.name,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (offer.description.isNotEmpty) ...[
                  const SizedBox(height: Space.xs),
                  Text(
                    offer.description,
                    style: TextStyle(color: c.onSurfaceVariant),
                  ),
                ],
                if (offer.amenities.isNotEmpty) ...[
                  const SizedBox(height: Space.m),
                  Wrap(
                    spacing: 14,
                    runSpacing: Space.s,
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
                            const SizedBox(width: Space.xs),
                            Text(
                              amenityLabel(a),
                              style: const TextStyle(fontSize: 13),
                            ),
                          ],
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: Space.m),
                const SizedBox(height: Space.s),
                SamplePrice(
                  price: offer.price,
                  suffix: '/ ${formatUnit(window)}',
                  large: true,
                ),
                const SizedBox(height: Space.m),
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
        ],
      ),
    );
  }
}
