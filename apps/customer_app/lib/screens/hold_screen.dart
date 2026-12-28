import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/exceptions.dart';
import '../domain/models.dart';
import '../domain/nickname.dart';
import '../ui/app_scope.dart';
import '../ui/format.dart';
import '../ui/motion.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../widgets/nickname_length_formatter.dart';
import 'booking_detail_screen.dart';

/// Màn 4: giữ chỗ 10 phút, nhập biệt danh, xác nhận.
class HoldScreen extends StatefulWidget {
  const HoldScreen({super.key, required this.hold, this.onMaybeBooked});

  final Hold hold;

  /// `true` từ lúc gửi xác nhận: chỗ này đã hoặc có thể đã thành đơn, màn mở nó không
  /// được trả phòng. `false` khi máy chủ trả lời chắc chắn là chưa.
  final void Function(bool maybeBooked)? onMaybeBooked;

  @override
  State<HoldScreen> createState() => _HoldScreenState();
}

class _HoldScreenState extends State<HoldScreen> with WidgetsBindingObserver {
  final _formKey = GlobalKey<FormState>();
  final _nickname = TextEditingController();
  Timer? _ticker;

  /// Thời gian giữ còn lại: mỗi giây chỉ thẻ đếm ngược dựng lại, không cả màn.
  late final ValueNotifier<Duration> _remaining;

  /// Chữ khung giờ đang hiện ("Hôm nay", "Mai" đổi khi qua nửa đêm).
  String? _windowLabel;

  /// Hộp "đơn có thể đã thành" đang mở.
  bool _asking = false;
  bool _expired = false;
  bool _submitting = false;
  bool _finished = false;

  /// Lần xác nhận trước không có phản hồi rõ (mất mạng, lỗi máy chủ): đơn có
  /// thể đã thành.
  bool _unsure = false;
  static const _unsureText =
      'Lần xác nhận trước chưa có phản hồi nên đơn có thể đã thành. Hãy xem '
      '"Đơn của tôi" trước khi đặt lại.';

  late AppServices _services;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _services = AppScope.of(context);
    if (_started) return;
    _started = true;
    final now = _services.clock();
    _remaining = ValueNotifier(widget.hold.remaining(now));
    _expired = widget.hold.isExpired(now);
    if (!_expired) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    }
  }

  /// Luôn tính lại từ thời điểm hết hạn, không trừ dần một biến,
  /// nên đúng cả khi app ra nền rồi quay lại.
  void _tick() {
    if (!mounted) return;
    final now = _services.clock();
    _remaining.value = widget.hold.remaining(now);
    // Đang chờ kết quả xác nhận thì không tự trả phòng: đơn có thể vừa thành công.
    if (widget.hold.isExpired(now) && !_submitting) {
      setState(_markExpired);
    } else if (formatWindow(widget.hold.window, now) != _windowLabel) {
      setState(() {});
    }
  }

  void _markExpired() {
    _expired = true;
    _ticker?.cancel();
    // Không trả được thì máy chủ tự nhả khi hết hạn.
    _services.repository.releaseHold(widget.hold.id).ignore();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_expired && !_finished) _tick();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _remaining.dispose();
    _nickname.dispose();
    super.dispose();
  }

  /// Sang "Đơn của tôi", bỏ mọi màn đang mở.
  void _openBookings() {
    _services.tabIndex.value = 1;
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  /// Bấm quay lại. Đang gửi thì chờ có kết quả. Chưa rõ kết quả thì đơn có thể đã
  /// thành: đặt lại từ đầu sẽ ra đơn thứ hai, nên chỉ cho thử lại hoặc xem đơn.
  Future<void> _onBack() async {
    if (_submitting || _asking) return;
    _asking = true;
    final open = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Đơn có thể đã thành'),
        content: const Text(_unsureText),
        actions: [
          TextButton(
            onPressed: () => popOnce(context, false),
            child: const Text('Ở lại'),
          ),
          FilledButton(
            onPressed: () => popOnce(context, true),
            child: const Text('Xem đơn của tôi'),
          ),
        ],
      ),
    );
    _asking = false;
    if (open == true && mounted) _openBookings();
  }

  Future<void> _confirm() async {
    if (_expired || _submitting) return;
    if (!_formKey.currentState!.validate()) {
      // Ô biệt danh có thể đang ở ngoài màn hình: cuộn tới để khách thấy lời nhắc.
      // Đợi lời nhắc được vẽ xong rồi cuộn tới đáy ô, nơi lời nhắc nằm.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final form = _formKey.currentContext;
        if (form != null) Scrollable.ensureVisible(form, alignment: 1);
      });
      return;
    }
    HapticFeedback.lightImpact();
    setState(() => _submitting = true);
    widget.onMaybeBooked?.call(true);
    try {
      final booking = await _services.repository.confirmHold(
        holdId: widget.hold.id,
        nickname: _nickname.text,
      );
      _finished = true;
      _ticker?.cancel();
      if (!mounted) return;
      final nav = Navigator.of(context);
      _services.tabIndex.value = 1;
      nav.popUntil((r) => r.isFirst);
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              BookingDetailScreen(booking: booking, justBooked: true),
        ),
      );
    } on HoldExpiredException {
      widget.onMaybeBooked?.call(false);
      if (!mounted) return;
      setState(() {
        _unsure = false;
        _submitting = false;
        _markExpired();
      });
    } on InvalidNicknameException catch (e) {
      widget.onMaybeBooked?.call(_unsure);
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      // Mất mạng hoặc lỗi máy chủ: cho bấm lại, đồng hồ vẫn chạy tiếp.
      // Đã một lần chưa rõ thì lần sau bị từ chối (vd. 429) cũng chưa hết chưa rõ.
      final unsure = _unsure || outcomeUnknown(e);
      widget.onMaybeBooked?.call(unsure);
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _unsure = unsure;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e is BookingException &&
                    (e is NetworkException || !outcomeUnknown(e))
                ? 'Chưa xác nhận được. ${e.message}'
                : 'Chưa xác nhận được, hãy thử lại',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = _services.clock();
    final hold = widget.hold;
    final t = Theme.of(context);
    final c = t.colorScheme;
    final total = hold.expiresAt.difference(hold.createdAt);
    final windowLabel = _windowLabel = formatWindow(hold.window, now);
    final price = SamplePrice(
      price: hold.price,
      suffix: '/ ${formatUnit(hold.window)}',
      large: true,
    );

    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final free = MediaQuery.sizeOf(context).height - keyboard;
    // Màn thấp (bàn phím mở, xoay ngang chữ to): bỏ dòng tóm tắt, chừa chỗ cho ô nhập;
    // khung giờ và giá vẫn có trong thẻ ở trên.
    final showSummary = free >= (keyboard > 0 ? 360 : 260) * textScale;
    final screen = Scaffold(
      appBar: AppBar(title: const Text('Giữ chỗ')),
      bottomNavigationBar: _expired
          ? null
          // Thanh đáy không tự né bàn phím: nâng lên khi còn đủ chỗ cho ô nhập.
          // Màn quá thấp thì thôi, khách xác nhận bằng nút "xong" trên bàn phím.
          : Padding(
              padding: EdgeInsets.only(
                bottom: free > 200 * textScale ? keyboard : 0,
              ),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showSummary) ...[
                        Wrap(
                          key: const Key('hold-summary'),
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: Space.s,
                          children: [
                            Text(
                              windowLabel,
                              style: TextStyle(
                                color: c.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                            SamplePrice(price: hold.price, prefix: 'Tổng'),
                          ],
                        ),
                        const SizedBox(height: Space.s),
                      ],
                      FilledButton(
                        onPressed: _submitting ? null : _confirm,
                        child: Text(
                          _submitting
                              ? 'Đang xác nhận...'
                              : 'Xác nhận đặt phòng',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      // Không dùng ListView: nó huỷ ô biệt danh khi nằm xa ngoài màn hình, mà nút
      // xác nhận vẫn bấm được.
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_expired)
                _ExpiredCard(
                  unsure: _unsure,
                  onRetry: _unsure
                      ? _openBookings
                      : () => Navigator.of(context).pop(),
                )
              else
                RepaintBoundary(
                  child: ValueListenableBuilder<Duration>(
                    valueListenable: _remaining,
                    builder: (context, remaining, _) => _CountdownCard(
                      remaining: remaining,
                      total: total,
                      urgent: remaining < const Duration(minutes: 1),
                    ),
                  ),
                ),
              if (_unsure && !_expired)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      'Chưa rõ đơn đã thành hay chưa. Bấm xác nhận lại, không bị '
                      'đặt trùng.',
                      key: const Key('confirm-unsure'),
                      style: TextStyle(
                        color: c.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(hold.hotelName, style: cardTitleStyle),
                      const SizedBox(height: 8),
                      InfoRow('Khu vực', hold.areaName),
                      InfoRow('Hạng phòng', hold.roomType.name),
                      InfoRow('Khung giờ', windowLabel),
                      const SizedBox(height: 6),
                      price,
                    ],
                  ),
                ),
              ),
              if (!_expired) ...[
                const SizedBox(height: 20),
                Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Biệt danh của bạn', style: t.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        'Trước khi bạn đến, khách sạn chỉ thấy biệt danh, mã đơn và '
                        'mã check-in. Đừng nhập tên thật hay số điện thoại. Khi nhận '
                        'phòng, khách sạn cần xem giấy tờ để khai báo lưu trú.',
                        style: TextStyle(
                          color: c.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        key: const Key('nickname'),
                        controller: _nickname,
                        inputFormatters: const [NicknameLengthFormatter()],
                        textInputAction: TextInputAction.done,
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        validator: validateNickname,
                        onFieldSubmitted: (_) => _confirm(),
                        decoration: const InputDecoration(
                          labelText: 'Biệt danh',
                          hintText: 'Ví dụ: Mây Trắng',
                          errorMaxLines: 3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  cancelDeadlineNote(hold.window),
                  style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
                ),
                const SizedBox(height: Space.s),
                Text(
                  'App chưa thu tiền khi bạn đặt phòng.',
                  style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return PopScope(
      canPop: !_submitting && !_unsure,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_onBack());
      },
      child: screen,
    );
  }
}

/// Đếm ngược giữ chỗ: số to, thanh tiến độ mượt, đổi màu và
/// thêm câu nhắc khi còn dưới 1 phút (không chỉ dựa vào màu).
class _CountdownCard extends StatelessWidget {
  const _CountdownCard({
    required this.remaining,
    required this.total,
    required this.urgent,
  });

  final Duration remaining;
  final Duration total;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final fg = urgent ? c.onTertiaryContainer : c.onPrimaryContainer;
    final value = total.inSeconds == 0
        ? 0.0
        : (remaining.inSeconds / total.inSeconds).clamp(0.0, 1.0);
    return AnimatedContainer(
      duration: motionDuration(context, Motion.state),
      padding: const EdgeInsets.all(Space.l),
      decoration: BoxDecoration(
        color: urgent ? c.tertiaryContainer : c.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Text(
            'Phòng được giữ cho bạn trong',
            textAlign: TextAlign.center,
            style: TextStyle(color: fg),
          ),
          const SizedBox(height: Space.s),
          Semantics(
            label:
                'Còn ${remaining.inMinutes} phút '
                '${remaining.inSeconds % 60} giây',
            excludeSemantics: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatCountdown(remaining),
                key: const Key('countdown'),
                style: TextStyle(
                  fontSize: 40,
                  height: 1.1,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: fg,
                ),
              ),
            ),
          ),
          const SizedBox(height: Space.s),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 4,
              backgroundColor: c.surface.withValues(alpha: 0.6),
              color: urgent ? c.tertiary : c.primary,
            ),
          ),
          if (urgent) ...[
            const SizedBox(height: Space.m),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.hourglass_bottom, size: 18, color: fg),
                const SizedBox(width: Space.s),
                Flexible(
                  child: Semantics(
                    // Vùng riêng: đồng hồ đổi mỗi giây không làm đọc lại.
                    container: true,
                    liveRegion: true,
                    child: Text(
                      'Sắp hết giờ, hãy xác nhận ngay.',
                      style: TextStyle(color: fg, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ExpiredCard extends StatelessWidget {
  const _ExpiredCard({required this.unsure, required this.onRetry});

  final bool unsure;

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Card(
      color: c.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            Icon(Icons.timer_off_outlined, size: 36, color: c.onErrorContainer),
            const SizedBox(height: 8),
            Semantics(
              container: true,
              liveRegion: true,
              child: Text(
                'Đã hết thời gian giữ chỗ',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: c.onErrorContainer,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              unsure
                  ? _HoldScreenState._unsureText
                  : 'Phòng đã được trả lại, đơn chưa được xác nhận. '
                        'Bạn có thể chọn lại khung giờ hoặc hạng phòng.',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.onErrorContainer),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: onRetry,
              child: Text(unsure ? 'Xem đơn của tôi' : 'Chọn lại'),
            ),
          ],
        ),
      ),
    );
  }
}
