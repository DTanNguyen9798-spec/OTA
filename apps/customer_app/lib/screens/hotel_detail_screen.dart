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
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../widgets/hotel_call.dart';
import '../widgets/hotel_directions.dart';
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

/// Số phòng kèm khung giờ đã dùng để hỏi, để không hiện giá của khung khác.
typedef _Offers = ({StayWindow window, List<RoomOffer> offers});

class _HotelDetailScreenState extends State<HotelDetailScreen> {
  late StayWindow _window = widget.window;
  late Future<_Offers> _offers;
  bool _started = false;
  RoomType? _busy;

  /// Số phòng tải được gần nhất, giữ trên màn khi tải lại hỏng.
  _Offers? _shown;

  /// Bảng chọn giờ đang mở: bấm đúp không mở bảng thứ hai.
  bool _picking = false;

  /// Hạng khách chạm chọn; thanh đáy đặt hạng này nếu còn phòng.
  RoomType? _selected;

  /// Ảnh đầu trang tải lỗi: đầu trang về nền giữ chỗ.
  final Set<String> _brokenImages = {};

  Hotel get _hotel => widget.listing.hotel;

  /// Hạng đầu tiên có ảnh, ưu tiên hạng còn phòng.
  RoomType? _headerType() {
    final offers = _shown?.offers ?? const <RoomOffer>[];
    for (final o in [
      ...offers.where((o) => o.roomsLeft > 0),
      ...offers.where((o) => o.roomsLeft == 0),
    ]) {
      final url = o.roomType.imageUrl;
      if (url != null && url.isNotEmpty) {
        return _brokenImages.contains(url) ? null : o.roomType;
      }
    }
    return null;
  }

  void _imageFailed(String url) {
    // Gọi từ lúc đang dựng ảnh: đợi xong khung hình mới dựng lại.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_brokenImages.contains(url)) {
        setState(() => _brokenImages.add(url));
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  void _load() {
    final window = _window;
    final future = AppScope.of(context).repository
        .offers(hotelId: _hotel.id, window: window)
        .then((offers) => (window: window, offers: offers));
    _offers = future;
    future.then<void>(
      (result) {
        if (identical(future, _offers)) _shown = result;
      },
      onError: (Object e) {
        if (identical(future, _offers) && !keepsShownData(e)) _shown = null;
      },
    );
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
    // Đang giữ chỗ thì không đổi khung: màn giữ chỗ sắp mở đè lên bảng chọn.
    if (_picking || _busy != null) return;
    _picking = true;
    final now = AppScope.of(context).clock();
    final w = await showStayPicker(
      context,
      initial: _window,
      now: now,
      rules: _hotel.rules,
    );
    _picking = false;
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
    // Bấm hai lần trước khi nút kịp khoá vẫn chỉ gửi một lần giữ.
    if (_busy != null || _picking) return;
    _busy = offer.roomType;
    _selected = offer.roomType;
    HapticFeedback.lightImpact();
    final s = AppScope.of(context);
    setState(() {});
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

  /// Hạng đang giữ hoặc đã chọn. Hạng khách đã chọn mà hết thì không tự đổi sang hạng
  /// khác (có thể đắt hơn): trả null để khách chọn lại. Chưa chọn thì lấy hạng còn
  /// phòng đầu tiên.
  RoomOffer? _current(List<RoomOffer> offers) {
    final wanted = _busy ?? _selected;
    for (final o in offers) {
      if (o.roomsLeft > 0 && (wanted == null || o.roomType == wanted)) return o;
    }
    return null;
  }

  void _select(RoomType type) {
    HapticFeedback.selectionClick();
    setState(() => _selected = type);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_Offers>(
      future: _offers,
      builder: (context, snap) {
        final loading = snap.connectionState != ConnectionState.done;
        // Đang tải lại hoặc tải lại hỏng, cùng khung giờ: giữ danh sách đang hiện.
        final usable = loading || !snap.hasError || keepsShownData(snap.error);
        final offers = usable && _shown?.window == _window
            ? _shown!.offers
            : null;
        return _scaffold(context, snap, loading, offers);
      },
    );
  }

  Widget _scaffold(
    BuildContext context,
    AsyncSnapshot<_Offers> snap,
    bool loading,
    List<RoomOffer>? offers,
  ) {
    final now = AppScope.of(context).clock();
    final t = Theme.of(context);
    final c = t.colorScheme;
    final current = offers == null ? null : _current(offers);
    final header = _headerType();

    final Widget list;
    if (offers == null) {
      list = loading
          ? const OfferListSkeleton()
          : ErrorState(error: snap.error, onRetry: () => setState(_reload));
    } else if (offers.isEmpty) {
      list = const EmptyState(
        icon: Icons.king_bed_outlined,
        message: 'Chưa có hạng phòng cho khung giờ này.',
      );
    } else {
      // Hạng hết phòng xếp cuối; trong mỗi nhóm giữ thứ tự máy chủ trả về.
      final sorted = [
        ...offers.where((o) => o.roomsLeft > 0),
        ...offers.where((o) => o.roomsLeft == 0),
      ];
      list = Column(
        children: [
          for (var i = 0; i < sorted.length; i++) ...[
            FadeSlideIn(
              index: i,
              child: _OfferCard(
                offer: sorted[i],
                window: _window,
                selected: sorted[i].roomType == current?.roomType,
                onSelect: _busy == null && sorted[i].roomsLeft > 0
                    ? () => _select(sorted[i].roomType)
                    : null,
                onChangeWindow: _busy == null ? _changeWindow : null,
              ),
            ),
            const SizedBox(height: Space.m),
          ],
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Chi tiết')),
      bottomNavigationBar: offers == null || offers.isEmpty
          ? null
          : _BookBar(
              offer: current,
              soldOut: offers.every((o) => o.roomsLeft == 0),
              window: _window,
              now: now,
              busy: _busy != null,
              onHold: current == null || loading || _busy != null
                  ? null
                  : () => _hold(current),
            ),
      // Xoay ngang: không để nội dung nằm dưới tai thỏ.
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              Space.xl,
              Space.xs,
              Space.xl,
              Space.xl,
            ),
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(Radii.sheet),
                // Chưa có ảnh khách sạn: mượn ảnh hạng phòng, ghi rõ tên hạng.
                child: RoomPhoto(
                  key: const Key('header-photo'),
                  seed: _hotel.name,
                  imageUrl: header?.imageUrl,
                  height: 168,
                  placeholderHeight: 104,
                  heroTag: 'hotel-photo-${_hotel.id}',
                  badge: header == null ? null : Pill(header.name),
                  onError: header == null
                      ? null
                      : () => _imageFailed(header.imageUrl!),
                ),
              ),
              const SizedBox(height: Space.l),
              Text(_hotel.name, style: t.textTheme.headlineSmall),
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
                    borderRadius: BorderRadius.circular(Radii.card),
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
                                    fontSize: 13,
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
              if (offers != null && !loading && snap.hasError) ...[
                StaleNotice(onRetry: () => setState(_reload)),
                const SizedBox(height: Space.s),
              ],
              list,
              const SizedBox(height: Space.s),
              _BeforeBooking(
                window: _window,
                canBook: offers?.any((o) => o.roomsLeft > 0) ?? false,
              ),
              const SizedBox(height: Space.m),
              // Dưới danh sách hạng phòng để không đẩy phòng ra khỏi màn đầu.
              HotelDirections(_hotel.place),
              HotelCall(_hotel.place),
            ],
          ),
        ),
      ),
    );
  }
}

/// Thanh đáy dính: hạng đang chọn, giờ nhận–trả, tổng giá và nút giữ chỗ.
class _BookBar extends StatelessWidget {
  const _BookBar({
    required this.offer,
    required this.soldOut,
    required this.window,
    required this.now,
    required this.busy,
    required this.onHold,
  });

  /// null: hạng đã chọn hết phòng, hoặc mọi hạng đều hết ([soldOut]).
  final RoomOffer? offer;
  final bool soldOut;
  final StayWindow window;
  final DateTime now;
  final bool busy;
  final VoidCallback? onHold;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final offer = this.offer;
    final muted = TextStyle(color: c.onSurfaceVariant, fontSize: 13);
    final size = MediaQuery.sizeOf(context);
    // Chữ rất to trên màn hẹp thì nút nằm riêng một hàng, không chen với giá.
    // Màn ngang đủ rộng: để cùng hàng, nếu không nút đẩy dòng giá khuất mất.
    final stacked =
        size.width < 600 && MediaQuery.textScalerOf(context).scale(1) > 1.5;
    final label = Text(
      offer == null
          ? formatWindow(window, now)
          : '${offer.roomType.name} · ${formatWindow(window, now)}',
      style: muted,
    );
    final price = offer == null
        ? null
        : SamplePrice(
            price: offer.price,
            prefix: 'Tổng',
            suffix: '/ ${formatUnit(window)}',
            large: true,
            priceSize: 22,
          );
    // Màn thấp và chữ to: giá lên trước, phần phải cuộn là nhãn khung giờ.
    final priceFirst =
        size.height / MediaQuery.textScalerOf(context).scale(1) < 420;
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (priceFirst) ...[?price, label] else ...[label, ?price],
      ],
    );
    final button = FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size(96, 54),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      ),
      onPressed: onHold,
      child: Text(
        offer == null
            ? (soldOut ? 'Hết phòng' : 'Hãy chọn hạng khác')
            : busy
            ? 'Đang giữ chỗ...'
            : 'Giữ chỗ ${holdDuration.inMinutes} phút',
        textAlign: TextAlign.center,
      ),
    );
    return Material(
      key: const Key('book-bar'),
      color: c.surface,
      shape: Border(top: BorderSide(color: c.outlineVariant)),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          // Chữ rất to hoặc xoay ngang: phần chữ cuộn được, nút ở đầu phần cuộn
          // hoặc nằm ngoài nên luôn hiện.
          constraints: BoxConstraints(
            // Xoay ngang cần rộng hơn một chút để dòng giá không bị cắt ngang.
            maxHeight: size.height * (size.height < 500 ? 0.46 : 0.4),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.xl,
              Space.s,
              Space.xl,
              Space.s,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (stacked)
                          summary
                        else ...[
                          // Khung giờ chiếm cả bề ngang: một dòng, thanh thấp hơn.
                          if (price != null && !priceFirst) label,
                          Row(
                            children: [
                              Expanded(child: price ?? label),
                              const SizedBox(width: Space.m),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth:
                                      MediaQuery.sizeOf(context).width * 0.38,
                                ),
                                child: button,
                              ),
                            ],
                          ),
                          if (price != null && priceFirst) label,
                        ],
                        if (offer != null) ...[
                          const SizedBox(height: Space.xs),
                          // Bản đủ điều kiện ở màn giữ chỗ, trước khi xác nhận.
                          Text(cancelDeadlineShort(window), style: muted),
                        ],
                      ],
                    ),
                  ),
                ),
                if (offer != null)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Không cần tài khoản · đặt bằng biệt danh',
                      maxLines: 1,
                      style: muted,
                    ),
                  ),
                if (stacked) ...[const SizedBox(height: Space.s), button],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Các lưu ý trước khi đặt, gom một chỗ.
class _BeforeBooking extends StatelessWidget {
  const _BeforeBooking({required this.window, required this.canBook});

  final StayWindow window;

  /// Còn hạng đặt được thì mới nói hạn huỷ.
  final bool canBook;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final muted = TextStyle(color: c.onSurfaceVariant);
    final sample = AppScope.of(context).repository.isSample;
    Widget row(IconData icon, Widget child) => Padding(
      padding: const EdgeInsets.only(top: Space.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c.primary),
          const SizedBox(width: Space.m),
          Expanded(child: child),
        ],
      ),
    );
    return Card(
      key: const Key('check-in-note'),
      child: Padding(
        padding: const EdgeInsets.all(Space.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Trước khi đặt', style: t.textTheme.titleMedium),
            row(
              Icons.timer_outlined,
              Text(
                'Giữ chỗ trong ${holdDuration.inMinutes} phút.',
                style: muted,
              ),
            ),
            if (canBook)
              row(
                Icons.event_busy_outlined,
                Text(cancelDeadlineNote(window), style: muted),
              ),
            row(
              Icons.badge_outlined,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Khi nhận phòng',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(idCheckNote, style: muted),
                ],
              ),
            ),
            row(
              Icons.payments_outlined,
              Text(
                '${sample ? 'Giá là giá mẫu. ' : ''}'
                'App chưa thu tiền khi bạn đặt phòng. Giá chưa gồm phụ thu phát '
                'sinh tại khách sạn (nếu có).',
                style: muted,
              ),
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
    required this.selected,
    required this.onSelect,
    required this.onChangeWindow,
  });

  /// Hạng hết phòng: mở bảng chọn khung giờ.
  final VoidCallback? onChangeWindow;

  final RoomOffer offer;
  final StayWindow window;
  final bool selected;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final soldOut = offer.roomsLeft == 0;
    final card = Card(
      clipBehavior: Clip.antiAlias,
      // Viền của hạng đang chọn; vẽ đè lên ảnh.
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Radii.card),
              side: BorderSide(color: c.primary, width: 2),
            )
          : null,
      borderOnForeground: true,
      child: InkWell(
        onTap: onSelect,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RoomPhoto(
              seed: offer.roomType.name,
              imageUrl: offer.roomType.imageUrl,
              height: 120,
              placeholderHeight: offerPhotoHeight,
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
                  Text(offer.roomType.name, style: cardTitleStyle),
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
                              // Chữ tự do: dài hơn dòng thì xuống dòng.
                              Flexible(
                                child: Text(
                                  a,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: Space.l),
                  Row(
                    children: [
                      Expanded(
                        child: SamplePrice(
                          price: offer.price,
                          suffix: '/ ${formatUnit(window)}',
                          large: true,
                          priceSize: 22,
                        ),
                      ),
                      if (!soldOut) ...[
                        const SizedBox(width: Space.s),
                        Icon(
                          selected ? Icons.check_circle : Icons.circle_outlined,
                          size: 24,
                          color: selected ? c.primary : c.outline,
                        ),
                      ],
                    ],
                  ),
                  if (soldOut) ...[
                    const SizedBox(height: Space.s),
                    OutlinedButton(
                      onPressed: onChangeWindow,
                      child: const Text('Đổi khung giờ'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      selected: selected,
      child: Pressable(enabled: onSelect != null, child: card),
    );
  }
}
