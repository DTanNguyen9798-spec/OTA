import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../alarm/alarm.dart';
import '../data/api_client.dart';
import '../data/channel_closing_api.dart';
import '../data/front_desk_store.dart';
import '../data/guest_lookup_api.dart';
import '../data/hotel_settings_api.dart';
import '../data/inbound_emails_api.dart';
import '../data/payment_reviews_api.dart';
import '../data/room_rates_api.dart';
import '../data/room_sales_api.dart';
import '../data/room_sales_store.dart';
import '../data/session.dart';
import '../data/settlements_api.dart';
import '../data/staff_api.dart';
import '../data/stay_guest_api.dart';
import '../push/push_service.dart';
import 'audit_log_screen.dart';
import 'desk_action.dart' show confirmAction;
import 'booking_list.dart';
import 'channel_booking_dialog.dart';
import 'channel_close_notice.dart';
import 'ending_soon_banner.dart';
import 'format.dart';
import 'full_day_banner.dart';
import 'guest_lookup_screen.dart';
import 'hotel_settings_screen.dart';
import 'inbound_emails_screen.dart';
import 'new_booking_banner.dart';
import 'payment_review_screen.dart';
import 'pop_block.dart';
import 'room_board.dart';
import 'room_rates_screen.dart';
import 'room_sales_screen.dart';
import 'room_timeline.dart';
import 'settlement_screen.dart';
import 'staff_screen.dart';
import 'stay_declaration_screen.dart';

/// Nhịp tự tải lại, dự phòng khi kênh báo đơn đứt. Nhận phòng, trả phòng,
/// chuyển phòng ở máy khác cũng chỉ thấy qua nhịp này.
const refreshEvery = Duration(seconds: 20);

/// Một nút trên thanh trên cùng: khoá, nhãn, biểu tượng, việc làm.
typedef _ShellAction = (String, String, IconData, VoidCallback);

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.store,
    required this.auth,
    this.ring = playAlarm,
    this.settingsApi,
    this.staffApi,
    this.roomRatesApi,
    this.roomSalesApi,
    this.paymentReviewsApi,
    this.settlementsApi,
    this.guestLookupApi,
    this.inboundEmailsApi,
    this.channelClosingApi,
    this.push,
  });

  final FrontDeskStore store;
  final AuthController auth;
  final void Function() ring;

  /// Mặc định gọi máy chủ bằng [AuthController.api]; test truyền bản giả.
  final HotelSettingsApi? settingsApi;

  /// Như [settingsApi], cho màn nhân viên và nhật ký.
  final StaffApi? staffApi;

  /// Như [settingsApi], cho màn bảng giá phòng.
  final RoomRatesApi? roomRatesApi;

  /// Như [settingsApi], cho khoá tạm phòng và số phòng mở bán.
  final RoomSalesApi? roomSalesApi;

  /// Như [settingsApi], cho màn duyệt chuyển khoản.
  final PaymentReviewsApi? paymentReviewsApi;

  /// Như [settingsApi], cho màn đối soát G2J và báo cáo theo kênh.
  final SettlementsApi? settlementsApi;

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
  int _lastPending = 0;
  final _notices = ScrollController();
  int _ticks = 0;
  late final AppLifecycleListener _lifecycle;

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

  @override
  void initState() {
    super.initState();
    widget.auth.addListener(_onAuth);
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
      },
    );
    // Đếm giây chờ của đơn mới và giờ còn lại của từng phòng.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      // Chuông kêu lại mỗi 3 giây tới khi mọi đơn được nhận.
      // Có thêm đơn thì kêu ngay, không chờ hết nhịp.
      final pending = widget.store.newBookings.length;
      if (pending == 0 || pending > _lastPending) _pendingSeconds = 0;
      // Đang cuộn xem thông báo mà có đơn mới: về đầu để thấy nút "Nhận đơn".
      if (pending > _lastPending && _notices.hasClients) _notices.jumpTo(0);
      _lastPending = pending;
      if (pending > 0 && _pendingSeconds++ % 3 == 0) widget.ring();
      if (++_ticks % refreshEvery.inSeconds == 0) {
        _refreshAll();
        _retryPush();
      }
      if (_ticks % _permissionsEvery.inSeconds == 0) _refreshPermissions();
      // Lễ tân tự đóng hộp thoại/form thì bỏ nút.
      if (_openNewBookings != null && _onTop) _hideOpenButton();
      setState(() {});
    });
  }

  @override
  void dispose() {
    widget.auth.removeListener(_onAuth);
    widget.push?.removeListener(_onPush);
    _hideOpenButton();
    _ticker.cancel();
    _notices.dispose();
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
      builder: (_) => RoomSalesScreen(sales: _sales, desk: widget.store),
    ),
  );

  /// Phòng đang khoá và lời nhắc nhập số mở bán, hiện tới khi mở khoá/nhập xong.
  List<Widget> _salesNotices() {
    if (!_sellsRooms) return const [];
    final locks = _sales.locks ?? const <RoomLock>[];
    return [
      if (locks.isNotEmpty)
        ListTile(
          key: const ValueKey('lockedRooms'),
          dense: true,
          leading: const Icon(Icons.lock),
          title: Text(
            'App đang ngừng bán phòng ${locks.map((l) => l.roomCode).join(', ')}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _openRoomSales,
        ),
      if (_sales.needsEntry)
        ListTile(
          key: const ValueKey('saleCapReminder'),
          dense: true,
          leading: const Badge(child: Icon(Icons.storefront_outlined)),
          title: const Text('Hôm nay chưa nhập số phòng mở bán trên app'),
          subtitle: const Text(saleCapHint),
          trailing: const Icon(Icons.chevron_right),
          onTap: _openRoomSales,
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

  void _openSettlements(Staff me) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SettlementScreen(
        api: widget.settlementsApi ?? HttpSettlementsApi(widget.auth.api),
        canLock: me.canLockSettlements,
        canUnlock: me.canUnlockSettlements,
      ),
    ),
  );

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

  Future<void> _logout() async {
    final ok = await confirmAction(
      context,
      title: 'Đăng xuất?',
      body: 'Ca sau đăng nhập bằng mã của mình.',
      action: 'Đăng xuất',
    );
    if (ok) await widget.auth.logout();
  }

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

  /// Màn hẹp (điện thoại) không đủ chỗ cho cả hàng nút: giữ các nút dùng
  /// liên tục, phần còn lại vào menu "Thêm".
  List<Widget> _appBarActions(
    FrontDeskStore store,
    Staff? me, {
    required bool wide,
  }) {
    final more = _moreActions(store, me);
    return [
      if (!_isAccountant)
        IconButton(
          tooltip: 'Tải lại',
          onPressed: _refreshAll,
          icon: const Icon(Icons.refresh),
        ),
      // Đứng gần đầu và không vào menu để chấm nhắc luôn thấy được.
      if (_sellsRooms)
        IconButton(
          key: const ValueKey('roomSales'),
          tooltip: 'Bán trên app: khoá phòng, số mở bán',
          onPressed: _openRoomSales,
          icon: ListenableBuilder(
            listenable: _sales,
            builder: (context, _) => Badge(
              isLabelVisible: _sales.needsEntry,
              child: const Icon(Icons.storefront_outlined),
            ),
          ),
        ),
      // Kế toán không có quyền tạo đơn (`operateBookings`), máy chủ cũng chặn.
      if (me != null && me.receivesBookings)
        IconButton(
          key: const ValueKey('channelBooking'),
          tooltip: 'Nhập đơn kênh',
          onPressed: () => showChannelBookingDialog(context, store),
          icon: const Icon(Icons.post_add),
        ),
      if (wide)
        for (final (key, label, icon, open) in more)
          IconButton(
            key: ValueKey(key),
            tooltip: label,
            onPressed: open,
            icon: Icon(icon),
          )
      else
        PopupMenuButton<VoidCallback>(
          key: const ValueKey('moreActions'),
          tooltip: 'Thêm',
          onSelected: (open) => open(),
          itemBuilder: (context) => [
            for (final (key, label, icon, open) in more)
              PopupMenuItem(
                key: ValueKey(key),
                value: open,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(icon),
                  title: Text(label),
                ),
              ),
          ],
        ),
    ];
  }

  /// Chỉ để ẩn hiện nút; máy chủ kiểm lại quyền ở mỗi lần gọi.
  List<_ShellAction> _moreActions(FrontDeskStore store, Staff? me) => [
    if (me != null && me.canLookupPastGuests)
      ('guestLookup', 'Tra khách cũ', Icons.person_search, _openGuestLookup),
    if (store.stayGuests case final api? when me != null && me.canDeclareStays)
      (
        'stayDeclarations',
        'Khai lưu trú',
        Icons.assignment_ind_outlined,
        () => _openDeclarations(api, me),
      ),
    ('hotelSettings', 'Cài đặt khách sạn', Icons.tune, _openSettings),
    ('roomRates', 'Bảng giá phòng', Icons.sell_outlined, _openRoomRates),
    if (me != null && me.canManageStaff)
      ('staffManage', 'Nhân viên', Icons.badge_outlined, () => _openStaff(me)),
    if (me != null && me.canApprovePayments)
      (
        'paymentReviews',
        'Duyệt chuyển khoản',
        Icons.fact_check_outlined,
        _openPaymentReviews,
      ),
    if (me != null && me.canApproveChannelBookings)
      (
        'inboundEmails',
        'Cần xem tay',
        Icons.mark_email_unread_outlined,
        () => _openInboundEmails(me),
      ),
    if (me != null && me.canViewSettlements)
      (
        'settlements',
        'Đối soát và báo cáo kênh',
        Icons.account_balance_outlined,
        () => _openSettlements(me),
      ),
    if (me != null && me.canViewAuditLog)
      ('auditLog', 'Nhật ký thao tác', Icons.history, _openAuditLog),
    ('logout', 'Đăng xuất', Icons.logout, _logout),
  ];

  /// Kế toán không có quyền xem phòng và đơn: hiện thẳng các mục mở được, thay vì màn
  /// lễ tân báo lỗi quyền.
  Widget _accountantHome(FrontDeskStore store, Staff? me) => Scaffold(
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
        for (final (key, label, icon, open) in _moreActions(store, me))
          ListTile(
            key: ValueKey(key),
            leading: Icon(icon),
            title: Text(label),
            onTap: open,
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final me = widget.auth.staff;
    if (_isAccountant) return _accountantHome(store, me);

    final scaffold = Scaffold(
      appBar: AppBar(
        title: Text(
          'Lễ tân · ${widget.auth.staff?.displayName ?? ''}',
          overflow: TextOverflow.ellipsis,
        ),
        actions: _appBarActions(store, me, wide: wide),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, _sales]),
        builder: (context, _) => LayoutBuilder(
          builder: (context, box) => Column(
            children: [
              // Thông báo nhiều (mất mạng, đơn mới, sắp hết giờ...) thì cuộn trong
              // nửa trên, không đẩy sơ đồ phòng ra khỏi màn hình điện thoại.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: box.maxHeight / 2),
                child: SingleChildScrollView(
                  key: const ValueKey('notices'),
                  controller: _notices,
                  child: Column(
                    children: [
                      // Đứng đầu để nút "Nhận đơn" không bị cuộn khuất.
                      NewBookingBanner(store: store),
                      if (!alarmReady)
                        const ListTile(
                          leading: Icon(Icons.notifications_off),
                          title: Text(
                            'Chuông đang tắt. Chạm vào màn hình để bật.',
                          ),
                        ),
                      if (store.backupAlertsPaused)
                        const ListTile(
                          key: ValueKey('backupAlertsPaused'),
                          leading: Icon(Icons.sms_failed_outlined),
                          title: Text(
                            'Tin nhắn dự phòng đang tắt: đã hết hạn mức tin hôm nay.',
                          ),
                          subtitle: Text(
                            'Chuông vẫn reo. Đơn chưa nhận sẽ không có tin nhắn báo lại.',
                          ),
                        ),
                      if (store.loadedAt != null && store.loadError != null)
                        ListTile(
                          leading: const Icon(Icons.cloud_off),
                          title: Text(
                            'Đang hiện dữ liệu lúc ${formatTime(store.loadedAt!)}',
                          ),
                          subtitle: Text(store.loadError!),
                          trailing: TextButton(
                            onPressed: store.refresh,
                            child: const Text('Thử lại'),
                          ),
                        ),
                      EndingSoonBanner(store: store),
                      FullDayBanner(store: store),
                      if (_seesCloseAlerts && _closeAlerts.isNotEmpty)
                        ChannelCloseNotice(
                          alerts: _closeAlerts,
                          now: store.now,
                        ),
                      ..._salesNotices(),
                      ..._emailNotices(me),
                    ],
                  ),
                ),
              ),
              if (store.busy) const LinearProgressIndicator(),
              Expanded(
                child: Row(
                  children: [
                    if (wide)
                      NavigationRail(
                        // Điện thoại xoay ngang: không đủ cao cho cả ba mục.
                        scrollable: true,
                        selectedIndex: _tab,
                        onDestinationSelected: _select,
                        labelType: NavigationRailLabelType.all,
                        destinations: const [
                          NavigationRailDestination(
                            icon: Icon(Icons.grid_view),
                            label: Text('Phòng'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.receipt_long),
                            label: Text('Đơn'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.view_timeline_outlined),
                            label: Text('Theo giờ'),
                          ),
                        ],
                      ),
                    Expanded(
                      // Giữ nguyên ô tìm và bộ lọc khi đổi tab.
                      child: _content(
                        store,
                        child: IndexedStack(
                          index: _tab,
                          children: [
                            RoomBoard(store: store),
                            BookingList(store: store),
                            // Chỉ dựng khi đang xem: mở tab là cuộn tới giờ hiện tại.
                            _tab == _timelineTab
                                ? RoomTimeline(
                                    store: store,
                                    lockedRoomCodes: {
                                      for (final lock
                                          in _sales.locks ?? const <RoomLock>[])
                                        lock.roomCode,
                                    },
                                  )
                                : const SizedBox.shrink(),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: _select,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.grid_view),
                  label: 'Phòng',
                ),
                NavigationDestination(
                  icon: Icon(Icons.receipt_long),
                  label: 'Đơn',
                ),
                NavigationDestination(
                  icon: Icon(Icons.view_timeline_outlined),
                  label: 'Theo giờ',
                ),
              ],
            ),
    );
    // Trình duyệt chỉ cho bật tiếng ngay trong lúc người dùng chạm.
    return Listener(onPointerUp: (_) => unlockAlarm(), child: scaffold);
  }
}
