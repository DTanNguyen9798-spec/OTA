import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../alarm/alarm.dart';
import '../data/api_client.dart';
import '../data/cash_shift_api.dart';
import '../data/channel_closing_api.dart';
import '../data/daily_report_api.dart';
import '../data/front_desk_store.dart';
import '../data/guest_lookup_api.dart';
import '../data/hotel_settings_api.dart';
import '../data/inbound_emails_api.dart';
import '../data/payment_reviews_api.dart';
import '../data/room_rates_api.dart';
import '../data/room_sales_api.dart';
import '../data/room_sales_store.dart';
import '../data/room_setup_api.dart';
import '../data/session.dart';
import '../data/settlements_api.dart';
import '../data/staff_api.dart';
import '../data/stay_guest_api.dart';
import '../push/push_service.dart';
import 'audit_log_screen.dart';
import 'desk_action.dart' show confirmAction;
import 'booking_detail.dart';
import 'booking_list.dart';
import 'cash_shift_screen.dart';
import 'channel_booking_dialog.dart';
import 'daily_report_screen.dart';
import 'channel_close_notice.dart';
import 'ending_soon_banner.dart';
import 'format.dart';
import 'full_day_banner.dart';
import 'guest_lookup_screen.dart';
import 'hotel_settings_screen.dart';
import 'inbound_emails_screen.dart';
import 'motion.dart';
import 'new_booking_banner.dart';
import 'payment_review_screen.dart';
import 'payments_dialog.dart';
import 'pop_block.dart';
import 'reminders.dart';
import 'room_board.dart';
import 'room_rates_screen.dart';
import 'room_sales_screen.dart';
import 'room_setup_screen.dart';
import 'room_timeline.dart';
import 'settlement_screen.dart';
import 'shell_menu.dart';
import 'staff_screen.dart';
import 'stay_declaration_screen.dart';

/// Nhịp tự tải lại, dự phòng khi kênh báo đơn đứt. Nhận phòng, trả phòng,
/// chuyển phòng ở máy khác cũng chỉ thấy qua nhịp này.
const refreshEvery = Duration(seconds: 20);

/// Phiên còn từ mức này trở xuống thì nhắc đăng nhập lại.
const _sessionWarnFrom = Duration(minutes: 30);

/// Ba màn chính, theo thứ tự trong [IndexedStack]: khoá, nhãn, biểu tượng.
const _tabs = [
  ('tab-rooms', 'Phòng', Icons.grid_view),
  ('tab-bookings', 'Đơn', Icons.receipt_long),
  ('tab-timeline', 'Theo giờ', Icons.view_timeline_outlined),
];

/// Rộng từ mức này thì menu là thanh bên, hẹp hơn là ngăn kéo.
const _wideFrom = 720.0;

bool _deviceAlarmReady() => alarmReady;

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.store,
    required this.auth,
    this.ring = playAlarm,
    this.isAlarmReady = _deviceAlarmReady,
    this.settingsApi,
    this.staffApi,
    this.roomRatesApi,
    this.roomSalesApi,
    this.roomSetupApi,
    this.paymentReviewsApi,
    this.settlementsApi,
    this.cashShiftApi,
    this.guestLookupApi,
    this.inboundEmailsApi,
    this.channelClosingApi,
    this.push,
  });

  final FrontDeskStore store;
  final AuthController auth;
  final void Function() ring;

  /// Chuông đã bật được chưa (web phải chạm trước); test truyền bản giả.
  final bool Function() isAlarmReady;

  /// Mặc định gọi máy chủ bằng [AuthController.api]; test truyền bản giả.
  final HotelSettingsApi? settingsApi;

  /// Như [settingsApi], cho màn nhân viên và nhật ký.
  final StaffApi? staffApi;

  /// Như [settingsApi], cho màn bảng giá phòng.
  final RoomRatesApi? roomRatesApi;

  /// Như [settingsApi], cho khoá tạm phòng và số phòng mở bán.
  final RoomSalesApi? roomSalesApi;

  /// Như [settingsApi], cho màn thêm hạng phòng và phòng.
  final RoomSetupApi? roomSetupApi;

  /// Như [settingsApi], cho màn duyệt chuyển khoản.
  final PaymentReviewsApi? paymentReviewsApi;

  /// Như [settingsApi], cho màn đối soát G2J và báo cáo theo kênh.
  final SettlementsApi? settlementsApi;

  /// Như [settingsApi], cho màn kết ca và phiếu kết ca.
  final CashShiftApi? cashShiftApi;

  /// Như [settingsApi], cho màn tra khách cũ.
  final GuestLookupApi? guestLookupApi;

  /// Như [settingsApi], cho màn thư kênh cần xem tay.
  final InboundEmailsApi? inboundEmailsApi;

  /// Như [settingsApi], cho ngưỡng và lời nhắc đóng kênh.
  final ChannelClosingApi? channelClosingApi;

  /// Bấm thông báo đơn mới thì mở tab đơn.
  final PushService? push;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  late final Timer _ticker;
  int _pendingSeconds = 0;
  Set<String> _lastPending = const {};
  final _notices = ScrollController();
  int _ticks = 0;
  late final AppLifecycleListener _lifecycle;
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  /// Nhịp 1 giây chỉ vẽ lại phần thân (đồng hồ, lời nhắc), không vẽ lại thanh
  /// trên và menu.
  final _clock = ValueNotifier<int>(0);

  /// Tab danh sách đơn trong [IndexedStack].
  static const _bookingsTab = 1;
  static const _timelineTab = 2;

  late final _sales = RoomSalesStore(
    widget.roomSalesApi ?? HttpRoomSalesApi(widget.auth.api),
  );

  /// Kế toán không thấy khoá phòng và số mở bán (`manageRoomSales`).
  bool get _sellsRooms => widget.auth.staff?.canManageRoomSales ?? false;

  void _loadSales() {
    if (_sellsRooms) unawaited(_sales.load());
  }

  bool get _isAccountant => widget.auth.staff?.isAccountant ?? false;

  InboundEmailsApi get _inboundEmailsApi =>
      widget.inboundEmailsApi ?? HttpInboundEmailsApi(widget.auth.api);

  bool get _handlesEmails =>
      widget.auth.staff?.canApproveChannelBookings ?? false;

  /// Số thư kênh chờ xem tay, `null` khi không có thư. Chỉ giữ con số, không
  /// giữ người gửi.
  String? _waitingEmails;

  /// Lượt đếm mới nhất: phản hồi của lượt cũ về muộn thì bỏ.
  int _countSeq = 0;

  /// Nhịp hỏi lại quyền khi app cứ mở suốt, không có `onResume`.
  static const _permissionsEvery = Duration(minutes: 5);

  /// Tải lỗi thì giữ số cũ: lỗi mạng đã báo ở chỗ khác.
  Future<void> _countEmails() async {
    if (!_handlesEmails) return;
    final seq = ++_countSeq;
    try {
      final (:items, :truncated) = await _inboundEmailsApi.list();
      if (!mounted || seq != _countSeq) return;
      setState(
        () => _waitingEmails = items.isEmpty
            ? null
            : '${items.length}${truncated ? '+' : ''}',
      );
    } on ApiException catch (e) {
      if (e.statusCode != 403 || !mounted || seq != _countSeq) return;
      // Vừa bị thu quyền: bỏ lời nhắc, hỏi lại quyền để bỏ cả nút. Chỉ hỏi
      // khi đang có lời nhắc, để `_onAuth` đếm lại không thành vòng lặp.
      if (_waitingEmails == null) return;
      setState(() => _waitingEmails = null);
      _refreshPermissions();
    }
  }

  ChannelClosingApi get _channelClosingApi =>
      widget.channelClosingApi ?? HttpChannelClosingApi(widget.auth.api);

  /// Kênh nên đóng theo lần tải gần nhất.
  List<ChannelCloseAlert> _closeAlerts = const [];

  /// Lượt tải mới nhất: phản hồi của lượt cũ về muộn thì bỏ.
  int _closeSeq = 0;

  bool get _seesCloseAlerts => widget.auth.staff?.receivesBookings ?? false;

  /// Lỗi thì im lặng. Mất mạng giữ lời nhắc cũ; 403, 404 (backend cũ) thì bỏ.
  Future<void> _loadCloseAlerts() async {
    if (!_seesCloseAlerts) return;
    final seq = ++_closeSeq;
    try {
      final alerts = await _channelClosingApi.closeAlerts();
      if (!mounted || seq != _closeSeq) return;
      setState(() => _closeAlerts = alerts);
    } on ApiException catch (e) {
      if (e.statusCode != 403 && e.statusCode != 404) return;
      if (!mounted || seq != _closeSeq) return;
      setState(() => _closeAlerts = const []);
    } on TypeError {
      return;
    } on FormatException {
      return;
    }
  }

  void _refreshAll() {
    unawaited(_countEmails());
    unawaited(_loadCloseAlerts());
    if (_isAccountant) return;
    unawaited(widget.store.refresh());
    _loadSales();
  }

  void _onPush() {
    if (widget.push?.takeOpenBookings() ?? false) {
      // Ngăn kéo đang mở thì che đơn mới.
      _scaffoldKey.currentState?.closeDrawer();
      setState(() => _tab = _bookingsTab);
      unawaited(widget.store.refresh());
      _showBookings();
    }
  }

  /// Nút nổi trên hộp thoại/form đang mở (SnackBar sẽ nằm khuất sau).
  OverlayEntry? _openNewBookings;

  bool get _onTop => ModalRoute.of(context)?.isCurrent ?? true;

  /// Không tự đóng màn hay hộp thoại nào (đang nhập dở, mật khẩu tạm chỉ hiện
  /// một lần): chỉ hiện nút "Xem đơn mới".
  void _showBookings() {
    if (_onTop) return _hideOpenButton();
    if (_openNewBookings != null) return;
    final entry = OverlayEntry(
      builder: (context) => Align(
        alignment: Alignment.topCenter,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: FilledButton.icon(
              key: const ValueKey('openNewBookings'),
              onPressed: _closeToBookings,
              icon: const Icon(Icons.notifications_active),
              label: const Text('Xem đơn mới'),
            ),
          ),
        ),
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(entry);
    _openNewBookings = entry;
  }

  /// Lễ tân bấm nút: đóng các màn đang mở. `popUntil` bỏ qua `PopScope`, nên
  /// tự dừng ở màn đang chặn đóng (đang gửi dở); lúc đó nút vẫn còn
  /// và báo lý do.
  void _closeToBookings() {
    setState(() => _tab = _bookingsTab);
    Route<Object?>? blocked;
    Navigator.of(context).popUntil((route) {
      if (route.isFirst) return true;
      if (route.popDisposition != RoutePopDisposition.doNotPop) return false;
      blocked = route;
      return true;
    });
    if (blocked case final route?) {
      // Bấm nhiều lần thì thay câu cũ, không xếp hàng.
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(popBlockReason(route))));
    }
    if (_onTop) _hideOpenButton();
  }

  void _hideOpenButton() {
    _openNewBookings
      ?..remove()
      ..dispose();
    _openNewBookings = null;
  }

  /// Đăng ký thông báo đẩy hỏng thì thử lại.
  void _retryPush() {
    final push = widget.push;
    if (push == null || push.registered) return;
    if (widget.auth.staff?.receivesBookings ?? false) {
      unawaited(push.register());
    }
  }

  void _onAuth() {
    setState(() {});
    // Quyền vừa được cấp (phản hồi đăng nhập không kèm) thì đếm ngay.
    if (_waitingEmails == null) unawaited(_countEmails());
  }

  /// Quyền duyệt cấp riêng không có trong phản hồi đăng nhập, và Chủ có thể
  /// cấp/thu giữa ca: hỏi lại máy chủ. Chủ luôn có quyền nên không cần hỏi.
  void _refreshPermissions() {
    if (widget.auth.staff?.role != 'owner') {
      unawaited(widget.auth.refreshStaff());
    }
  }

  /// Có thêm đơn thì kêu ngay khi dữ liệu về, không chờ nhịp đếm: trình duyệt
  /// có thể giãn bộ đếm giờ của tab ẩn tới khoảng 1 phút.
  void _onDesk() {
    // So mã đơn, không so số lượng: đơn cũ được nhận đúng lúc đơn mới tới.
    final pending = {for (final b in widget.store.newBookings) b.id};
    final more = !_lastPending.containsAll(pending);
    _lastPending = pending;
    if (!more) return;
    // Đang cuộn xem thông báo mà có đơn mới: về đầu để thấy nút "Nhận đơn".
    if (_notices.hasClients) _notices.jumpTo(0);
    // Ngăn kéo đang mở thì che đơn mới.
    _scaffoldKey.currentState?.closeDrawer();
    _pendingSeconds = 0;
    widget.ring();
  }

  @override
  void initState() {
    super.initState();
    widget.auth.addListener(_onAuth);
    widget.store.addListener(_onDesk);
    _refreshPermissions();
    _loadSales();
    unawaited(_countEmails());
    unawaited(_loadCloseAlerts());
    widget.push?.addListener(_onPush);
    // Mở app bằng thông báo khi chưa đăng nhập: vào được thì mở tab đơn luôn.
    if (widget.push?.takeOpenBookings() ?? false) _tab = _bookingsTab;
    // Mở lại app sau khi khoá màn hình: không chờ tới nhịp sau.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _refreshAll();
        _refreshPermissions();
        _retryPush();
        unawaited(widget.push?.checkPermission());
      },
    );
    // Đếm giây chờ của đơn mới và giờ còn lại của từng phòng.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      // Chuông kêu lại mỗi 3 giây tới khi mọi đơn được nhận.
      // Đọc thẳng store: vừa bấm nhận xong thì không kêu thêm tiếng nào.
      final waiting = widget.store.newBookings.isNotEmpty;
      if (waiting && ++_pendingSeconds % 3 == 0) widget.ring();
      _onDesk();
      if (++_ticks % refreshEvery.inSeconds == 0) {
        _refreshAll();
        _retryPush();
      }
      if (_ticks % _permissionsEvery.inSeconds == 0) _refreshPermissions();
      // Lễ tân tự đóng hộp thoại/form thì bỏ nút.
      if (_openNewBookings != null && _onTop) _hideOpenButton();
      _clock.value++;
    });
  }

  @override
  void dispose() {
    widget.auth.removeListener(_onAuth);
    widget.store.removeListener(_onDesk);
    widget.push?.removeListener(_onPush);
    _hideOpenButton();
    _ticker.cancel();
    _notices.dispose();
    _clock.dispose();
    _lifecycle.dispose();
    _sales.dispose();
    super.dispose();
  }

  void _select(int index) => setState(() => _tab = index);

  Future<void> _openSettings() async {
    final canSetNonRefundable =
        widget.auth.staff?.canManageNonRefundableChannels ?? false;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HotelSettingsScreen(
          api: widget.settingsApi ?? HttpHotelSettingsApi(widget.auth.api),
          canManage: widget.auth.staff?.canManageHotel ?? false,
          canAssignArea: widget.auth.staff?.canAssignHotelArea ?? false,
          canSetNonRefundable: canSetNonRefundable,
          channelApi: _channelClosingApi,
        ),
      ),
    );
    // Ngưỡng đóng kênh có thể vừa đổi.
    if (mounted) unawaited(_loadCloseAlerts());
    // Kênh không hoàn tiền có thể vừa đổi: tải lại để ô đánh dấu đúng ngay.
    if (canSetNonRefundable && mounted) await widget.store.refresh();
  }

  void _openRoomSales() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => RoomSalesScreen(
        sales: _sales,
        desk: widget.store,
        staffName: widget.auth.staff?.displayName,
      ),
    ),
  );

  Set<String> get _lockedRoomCodes => {
    for (final lock in _sales.locks ?? const <RoomLock>[]) lock.roomCode,
  };

  /// Lời nhắc gộp được; cảnh báo cần thấy ngay nằm riêng trong `build`.
  List<Reminder> _reminders(FrontDeskStore store, Staff? me) => [
    ..._salesNotices(),
    for (final notice in _emailNotices(me)) (label: 'thư kênh', child: notice),
  ];

  /// Phòng đang khoá và lời nhắc nhập số mở bán, hiện tới khi mở khoá/nhập xong.
  List<Reminder> _salesNotices() {
    if (!_sellsRooms) return const [];
    final locks = _sales.locks ?? const <RoomLock>[];
    return [
      if (locks.isNotEmpty)
        (
          label: 'phòng ngừng bán',
          child: ListTile(
            key: const ValueKey('lockedRooms'),
            dense: true,
            leading: const Icon(Icons.lock),
            title: Text(
              'App đang ngừng bán phòng ${locks.map((l) => l.roomCode).join(', ')}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openRoomSales,
          ),
        ),
      if (_sales.needsEntry)
        (
          label: 'số mở bán',
          child: ListTile(
            key: const ValueKey('saleCapReminder'),
            dense: true,
            leading: const Badge(child: Icon(Icons.storefront_outlined)),
            title: const Text('Hôm nay chưa nhập số phòng mở bán trên app'),
            subtitle: const Text(saleCapHint),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openRoomSales,
          ),
        ),
    ];
  }

  void _openRoomRates() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => RoomRatesScreen(
        api: widget.roomRatesApi ?? HttpRoomRatesApi(widget.auth.api),
        canManage: widget.auth.staff?.canManageHotel ?? false,
      ),
    ),
  );

  Future<void> _openRoomSetup() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RoomSetupScreen(
          api: widget.roomSetupApi ?? HttpRoomSetupApi(widget.auth.api),
          desk: widget.store,
        ),
      ),
    );
    if (!mounted) return;
    // Hạng, phòng mới đổi số mở bán và lời nhắc đóng kênh.
    _loadSales();
    unawaited(_loadCloseAlerts());
  }

  StaffApi get _staffApi => widget.staffApi ?? HttpStaffApi(widget.auth.api);

  void _openStaff(Staff me) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => StaffScreen(api: _staffApi, me: me),
    ),
  );

  void _openPaymentReviews() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PaymentReviewScreen(
        api: widget.paymentReviewsApi ?? HttpPaymentReviewsApi(widget.auth.api),
      ),
    ),
  );

  Future<void> _openInboundEmails(Staff me) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => InboundEmailsScreen(
          api: _inboundEmailsApi,
          canViewRaw: me.canViewRawEmails,
          onEnterBooking: me.receivesBookings
              ? (context) => showChannelBookingDialog(context, widget.store)
              : null,
        ),
      ),
    );
    // Vừa đóng thư xong thì số giảm ngay.
    if (mounted) await _countEmails();
  }

  /// Thư kênh nằm im là đơn có thể bị bỏ lỡ: nhắc tới khi đóng hết thư.
  List<Widget> _emailNotices(Staff? me) {
    final count = _waitingEmails;
    if (count == null || me == null || !_handlesEmails) return const [];
    return [
      ListTile(
        key: const ValueKey('waitingEmails'),
        dense: true,
        leading: const Badge(child: Icon(Icons.mark_email_unread_outlined)),
        title: Text('$count thư kênh cần xem tay'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _openInboundEmails(me),
      ),
    ];
  }

  CashShiftApi get _cashShiftApi =>
      widget.cashShiftApi ?? HttpCashShiftApi(widget.auth.api);

  void _openCashShiftHistory() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => CashShiftsScreen(api: _cashShiftApi),
    ),
  );

  void _openCashShift(Staff me) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => CashShiftScreen(
        api: _cashShiftApi,
        onOpenHistory: me.canViewCashShifts ? _openCashShiftHistory : null,
      ),
    ),
  );

  void _openDailyReport() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          DailyReportScreen(api: HttpDailyReportApi(widget.auth.api)),
    ),
  );

  void _openSettlements(Staff me) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SettlementScreen(
        api: widget.settlementsApi ?? HttpSettlementsApi(widget.auth.api),
        canLock: me.canLockSettlements,
        canUnlock: me.canUnlockSettlements,
        openLine: _settlementLineOpener(me),
      ),
    ),
  );

  /// Bấm dòng đối soát: người vận hành đơn mở chi tiết đơn; Kế toán máy chủ không cho
  /// xem đơn (`operateBookings`) nên chỉ mở phần giá và khoản thu, để xem.
  Future<void> Function(BuildContext, G2jLine)? _settlementLineOpener(
    Staff me,
  ) {
    final store = widget.store;
    if (me.receivesBookings) {
      return (context, line) async {
        await showFetchedBookingDetail(context, store, line.bookingId);
        // Đóng hộp khi đang gửi: chờ ghi xong mới tải lại số đối soát.
        await store.whenIdle();
      };
    }
    final payments = store.payments;
    if (payments == null || !canViewPayments(me.role)) return null;
    return (context, line) => showPayments(
      context,
      payments,
      line.bookingId,
      canRecord: canRecordPayments(me.role),
      canEditLockedPrice: canEditLockedPrice(me.role),
      cancelled: line.bookingStatus == 'cancelled',
    );
  }

  void _openGuestLookup() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => GuestLookupScreen(
        api: widget.guestLookupApi ?? HttpGuestLookupApi(widget.auth.api),
        stayGuests: widget.store.stayGuests,
      ),
    ),
  );

  void _openDeclarations(StayGuestApi api, Staff me) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => StayDeclarationScreen(
            api: api,
            canViewPast: me.canViewPastGuests,
            canDelete: me.canDeleteStayGuests,
          ),
        ),
      );

  void _openAuditLog() => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => AuditLogScreen(api: _staffApi)),
  );

  /// [again]: đăng nhập lại vì phiên sắp hết, vẫn là đăng xuất rồi vào lại.
  Future<void> _logout({bool again = false}) async {
    final ok = await confirmAction(
      context,
      title: again ? 'Đăng nhập lại?' : 'Đăng xuất?',
      body: again
          ? 'App về màn đăng nhập, cần mật khẩu của bạn. Đơn mới không kêu tới '
                'khi đăng nhập xong.'
          : 'Ca sau đăng nhập bằng mã của mình.',
      action: again ? 'Đăng nhập lại' : 'Đăng xuất',
    );
    if (ok) await widget.auth.logout();
  }

  /// Hết phiên là về màn đăng nhập, chuông đơn mới tắt theo: nhắc trước để đăng
  /// nhập lại lúc quầy rảnh. Quá hạn hơn một phút mà máy chủ vẫn nhận thì là đồng
  /// hồ máy sai (hết hạn thật đã bị đưa ra ở nhịp tải lại), không nhắc nữa.
  Widget? _sessionNotice(FrontDeskStore store) {
    final left = widget.auth.sessionLeft;
    if (left == null ||
        left > _sessionWarnFrom ||
        left < const Duration(minutes: -1)) {
      return null;
    }
    return WarningRow(
      key: const ValueKey('sessionEnding'),
      icon: Icons.timer_outlined,
      title: left.inMinutes < 1
          ? 'Phiên đăng nhập sắp hết'
          : 'Phiên đăng nhập còn ${formatDuration(left)}',
      subtitle:
          'Hết phiên thì đơn mới không kêu. Hãy đăng nhập lại trước khi hết.',
      // Đang mất mạng mà thoát ra thì không đăng nhập lại được.
      trailing: store.loadError != null
          ? null
          : TextButton(
              key: const ValueKey('signInAgain'),
              onPressed: () => _logout(again: true),
              child: const Text('Đăng nhập lại'),
            ),
    );
  }

  Widget? _pushNotice() {
    final problem = widget.push?.problem;
    if (problem == null) return null;
    return WarningRow(
      key: const ValueKey('pushProblem'),
      icon: Icons.phonelink_erase,
      title: 'Máy này không nhận thông báo khi tắt màn hình',
      subtitle: switch (problem) {
        PushProblem.denied =>
          'Mở cài đặt của điện thoại, tìm app này, mục Thông báo, bật cho phép '
              'rồi mở lại app.',
        PushProblem.failed =>
          'App đang tự thử lại. Vẫn còn dòng này thì kiểm tra mạng, đóng hẳn '
              'app rồi mở lại. Trong lúc đó giữ màn hình sáng.',
      },
    );
  }

  /// Thân luôn nằm cùng một chỗ trong cây: xoay máy không mất chữ đang gõ.
  Widget _withSideBar(Widget? sideBar, Widget body) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ?sideBar,
      Expanded(key: const ValueKey('shellBody'), child: body),
    ],
  );

  Widget _content(FrontDeskStore store, {required Widget child}) {
    if (store.loadedAt != null) return child;
    final error = store.loadError;
    if (error == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Text(error, textAlign: TextAlign.center),
            FilledButton(
              onPressed: store.refresh,
              child: const Text('Thử lại'),
            ),
          ],
        ),
      ),
    );
  }

  /// Nút trên thanh trên cùng. Màn rộng đã có thanh bên; màn hẹp giữ các nút
  /// dùng liên tục, phần còn lại ở ngăn kéo.
  List<Widget> _appBarActions(List<ShellItem> items, {required bool wide}) => [
    if (!_isAccountant)
      IconButton(
        tooltip: 'Tải lại',
        onPressed: _refreshAll,
        icon: const Icon(Icons.refresh),
      ),
    if (!wide)
      for (final item in items)
        if (_onAppBar(item.id))
          IconButton(
            key: ValueKey(item.id),
            tooltip: item.id == 'roomSales'
                ? 'Bán trên app: khoá phòng, số mở bán'
                : item.label,
            onPressed: item.onTap,
            icon: switch (item.badge) {
              (final listenable, final visible) => ListenableBuilder(
                listenable: listenable,
                builder: (context, _) =>
                    Badge(isLabelVisible: visible(), child: Icon(item.icon)),
              ),
              null => Icon(item.icon),
            },
          ),
    // Thanh bên có thể phải cuộn mới thấy mục bán phòng: chấm nhắc vẫn phải
    // luôn thấy được.
    if (wide && _sellsRooms)
      ListenableBuilder(
        listenable: _sales,
        builder: (context, _) => _sales.needsEntry
            ? TextButton.icon(
                key: const ValueKey('saleCapShortcut'),
                onPressed: _openRoomSales,
                icon: const Badge(child: Icon(Icons.storefront_outlined)),
                label: const Text('Nhập số mở bán'),
              )
            : const SizedBox.shrink(),
      ),
  ];

  static bool _onAppBar(String id) =>
      id == 'roomSales' || id == 'channelBooking';

  /// Chỉ để ẩn hiện mục; máy chủ kiểm lại quyền ở mỗi lần gọi.
  List<ShellItem> _menuItems(FrontDeskStore store, Staff? me) => [
    // Kế toán không có quyền tạo đơn (`operateBookings`), máy chủ cũng chặn.
    if (me != null && me.receivesBookings)
      ShellItem(
        'channelBooking',
        'Nhập đơn kênh',
        Icons.post_add,
        () => showChannelBookingDialog(context, store),
        group: ShellGroup.operations,
      ),
    if (me != null && me.canLookupPastGuests)
      ShellItem(
        'guestLookup',
        'Tra khách cũ',
        Icons.person_search,
        _openGuestLookup,
        group: ShellGroup.operations,
      ),
    if (store.stayGuests case final api? when me != null && me.canDeclareStays)
      ShellItem(
        'stayDeclarations',
        'Khai lưu trú',
        Icons.assignment_ind_outlined,
        () => _openDeclarations(api, me),
        group: ShellGroup.operations,
      ),
    if (me != null && me.canCloseCashShifts)
      ShellItem(
        'cashShift',
        'Kết ca',
        Icons.point_of_sale_outlined,
        () => _openCashShift(me),
        group: ShellGroup.money,
      ),
    if (me != null && me.canViewCashShifts)
      ShellItem(
        'cashShifts',
        'Phiếu kết ca',
        Icons.receipt_long_outlined,
        _openCashShiftHistory,
        group: ShellGroup.money,
      ),
    if (me != null && me.canApprovePayments)
      ShellItem(
        'paymentReviews',
        'Duyệt chuyển khoản',
        Icons.fact_check_outlined,
        _openPaymentReviews,
        group: ShellGroup.money,
      ),
    if (me != null && me.canViewSettlements) ...[
      ShellItem(
        'dailyReport',
        'Báo cáo ngày',
        Icons.today_outlined,
        _openDailyReport,
        group: ShellGroup.money,
      ),
      ShellItem(
        'settlements',
        'Đối soát và báo cáo kênh',
        Icons.account_balance_outlined,
        () => _openSettlements(me),
        group: ShellGroup.money,
      ),
    ],
    if (_sellsRooms)
      ShellItem(
        'roomSales',
        'Khoá phòng, số mở bán',
        Icons.storefront_outlined,
        _openRoomSales,
        group: ShellGroup.sales,
        badge: (_sales, () => _sales.needsEntry),
      ),
    ShellItem(
      'roomRates',
      'Bảng giá phòng',
      Icons.sell_outlined,
      _openRoomRates,
      group: ShellGroup.sales,
    ),
    if (me != null && me.canApproveChannelBookings)
      ShellItem(
        'inboundEmails',
        'Cần xem tay',
        Icons.mark_email_unread_outlined,
        () => _openInboundEmails(me),
        group: ShellGroup.sales,
      ),
    if (me != null && me.canManageStaff)
      ShellItem(
        'staffManage',
        'Nhân viên',
        Icons.badge_outlined,
        () => _openStaff(me),
        group: ShellGroup.manage,
      ),
    if (me != null && me.canManageRooms)
      ShellItem(
        'roomSetup',
        'Hạng phòng và phòng',
        Icons.meeting_room_outlined,
        _openRoomSetup,
        group: ShellGroup.manage,
      ),
    ShellItem(
      'hotelSettings',
      'Cài đặt khách sạn',
      Icons.tune,
      _openSettings,
      group: ShellGroup.manage,
    ),
    if (me != null && me.canViewAuditLog)
      ShellItem(
        'auditLog',
        'Nhật ký thao tác',
        Icons.history,
        _openAuditLog,
        group: ShellGroup.manage,
      ),
    ShellItem('logout', 'Đăng xuất', Icons.logout, _logout),
  ];

  Widget _drawer(List<ShellItem> items) => Drawer(
    // Chừa lại một dải bên phải để chạm ra ngoài mà đóng.
    width: math.min(304, MediaQuery.sizeOf(context).width - 56),
    child: SafeArea(
      child: ShellMenu(
        items: [
          for (final item in items)
            ShellItem(
              // Nút cùng việc trên thanh trên đã giữ khoá gốc.
              _onAppBar(item.id) ? 'menu-${item.id}' : item.id,
              item.label,
              item.icon,
              () {
                _scaffoldKey.currentState?.closeDrawer();
                item.onTap();
              },
              group: item.group,
              badge: item.badge,
            ),
        ],
      ),
    ),
  );

  Widget _sideBar(List<ShellItem> items) => RepaintBoundary(
    child: Material(
      key: const ValueKey('sideBar'),
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        right: false,
        child: SizedBox(
          width: 232,
          child: ShellMenu(
            items: [
              for (final (index, (id, label, icon)) in _tabs.indexed)
                ShellItem(
                  id,
                  label,
                  icon,
                  () => _select(index),
                  group: ShellGroup.operations,
                  selected: index == _tab,
                ),
              ...items,
            ],
          ),
        ),
      ),
    ),
  );

  /// Kế toán không có quyền xem phòng và đơn: hiện thẳng các mục mở được, thay vì màn
  /// lễ tân báo lỗi quyền.
  Widget _accountantHome(FrontDeskStore store, Staff? me) {
    final items = _menuItems(store, me);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Kế toán · ${me?.displayName ?? ''}',
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: ListView(
        key: const ValueKey('accountantHome'),
        children: [
          ..._emailNotices(me),
          ...shellMenuGroups(context, items),
          const Divider(),
          for (final item in items)
            if (item.group == null) ShellMenuTile(item),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final wide = MediaQuery.sizeOf(context).width >= _wideFrom;
    final me = widget.auth.staff;
    final addRooms = me != null && me.canManageRooms ? _openRoomSetup : null;
    if (_isAccountant) return _accountantHome(store, me);

    final items = _menuItems(store, me);
    final scaffold = Scaffold(
      key: _scaffoldKey,
      drawer: wide ? null : _drawer(items),
      appBar: AppBar(
        leading: wide
            ? null
            : IconButton(
                key: const ValueKey('moreActions'),
                tooltip: 'Menu',
                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                icon: const Icon(Icons.menu),
              ),
        title: Text(
          'Lễ tân · ${widget.auth.staff?.displayName ?? ''}',
          overflow: TextOverflow.ellipsis,
        ),
        actions: _appBarActions(items, wide: wide),
      ),
      body: _withSideBar(
        wide ? _sideBar(items) : null,
        ListenableBuilder(
          listenable: Listenable.merge([store, _sales, _clock]),
          builder: (context, _) => LayoutBuilder(
            builder: (context, box) => Column(
              children: [
                // Thông báo nhiều (mất mạng, đơn mới, sắp hết giờ...) thì cuộn trong
                // khung trên, không đẩy sơ đồ phòng ra khỏi màn hình điện thoại.
                // 60% để đơn mới, chuông tắt, sắp hết giờ và cảnh báo bán trùng
                // cùng thấy được trên màn 390x844. Màn thấp (điện thoại xoay ngang)
                // thì 40%, không thì sơ đồ giờ chỉ còn một dải không dùng được.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight:
                        box.maxHeight * (box.maxHeight < 400 ? 0.4 : 0.6),
                  ),
                  child: Scrollbar(
                    controller: _notices,
                    // Khung thấp: thanh cuộn luôn hiện để biết còn thông báo bên dưới.
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      key: const ValueKey('notices'),
                      controller: _notices,
                      // Nền của ListTile vẽ lên Material gần nhất: không có lớp
                      // này thì nó tràn khỏi khung cuộn, đè lên phần bên dưới.
                      child: Material(
                        type: MaterialType.transparency,
                        child: Column(
                          children: [
                            // Đứng đầu để nút "Nhận đơn" không bị cuộn khuất.
                            NewBookingBanner(store: store),
                            if (!widget.isAlarmReady())
                              const WarningRow(
                                icon: Icons.notifications_off,
                                title: 'Chuông đang tắt. Chạm vào màn hình để bật.',
                              ),
                            ?_sessionNotice(store),
                            if (store.loadedAt != null &&
                                store.loadError != null)
                              WarningRow(
                                icon: Icons.cloud_off,
                                title:
                                    'Đang hiện dữ liệu lúc ${formatTime(store.loadedAt!)}',
                                subtitle: store.loadError,
                                trailing: TextButton(
                                  onPressed: store.refresh,
                                  child: const Text('Thử lại'),
                                ),
                              ),
                            // Cảnh báo bán trùng: luôn thấy, không gộp.
                            FullDayBanner(store: store),
                            EndingSoonBanner(store: store),
                            if (_seesCloseAlerts && _closeAlerts.isNotEmpty)
                              ChannelCloseNotice(
                                alerts: _closeAlerts,
                                now: store.now,
                              ),
                            if (store.backupAlertsPaused)
                              const WarningRow(
                                key: ValueKey('backupAlertsPaused'),
                                icon: Icons.sms_failed_outlined,
                                title: 'Tin nhắn dự phòng đang tắt: đã hết hạn mức tin hôm nay.',
                                subtitle: 'Chuông vẫn reo. Đơn chưa nhận sẽ không có tin nhắn báo lại.',
                              ),
                            ?_pushNotice(),
                            Reminders(
                              key: const ValueKey('reminderStrip'),
                              items: _reminders(store, me),
                              // Màn thấp mà có đơn mới: banner đã chiếm gần hết
                              // khung, lời nhắc chỉ còn chỗ cho một dòng.
                              compact:
                                  box.maxHeight < 400 &&
                                  store.newBookings.isNotEmpty,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (store.busy) const LinearProgressIndicator(),
                Expanded(
                  // Giữ nguyên ô tìm và bộ lọc khi đổi tab.
                  child: _content(
                    store,
                    child: FadeOnChange(
                      value: _tab,
                      child: IndexedStack(
                        index: _tab,
                        children: [
                          RoomBoard(
                            store: store,
                            lockedRoomCodes: _lockedRoomCodes,
                            onAddRooms: addRooms,
                          ),
                          BookingList(store: store),
                          // Chỉ dựng khi đang xem: mở tab là cuộn tới giờ hiện tại.
                          _tab == _timelineTab
                              ? RoomTimeline(
                                  store: store,
                                  onNewChannelBooking:
                                      me != null && me.receivesBookings
                                      ? (start, typeCode) =>
                                            showChannelBookingDialog(
                                              context,
                                              store,
                                              start: start,
                                              typeCode: typeCode,
                                            )
                                      : null,
                                  lockedRoomCodes: _lockedRoomCodes,
                                  onAddRooms: addRooms,
                                )
                              : const SizedBox.shrink(),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: _select,
              destinations: [
                for (final (_, label, icon) in _tabs)
                  NavigationDestination(icon: Icon(icon), label: label),
              ],
            ),
    );
    // Trình duyệt chỉ cho bật tiếng ngay trong lúc người dùng chạm.
    return Listener(onPointerUp: (_) => unlockAlarm(), child: scaffold);
  }
}
