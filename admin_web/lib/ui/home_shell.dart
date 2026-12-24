import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/session.dart';
import 'areas_screen.dart';
import 'audit_log_screen.dart';
import 'channel_room_map_screen.dart';
import 'channel_senders_screen.dart';
import 'channel_terms_screen.dart';
import 'channels_screen.dart';
import 'common.dart';
import 'hotels_screen.dart';
import 'inbound_emails_screen.dart';
import 'settings_screen.dart';
import 'unblock_screen.dart';

typedef _Section = ({IconData icon, IconData selected, String label});

const List<_Section> _sections = [
  (icon: Icons.settings_outlined, selected: Icons.settings, label: 'Cài đặt'),
  (icon: Icons.map_outlined, selected: Icons.map, label: 'Khu vực'),
  (icon: Icons.hub_outlined, selected: Icons.hub, label: 'Kênh'),
  (
    icon: Icons.receipt_long_outlined,
    selected: Icons.receipt_long,
    label: 'Điều khoản kênh',
  ),
  (icon: Icons.lock_open_outlined, selected: Icons.lock_open, label: 'Mở chặn'),
  (icon: Icons.hotel_outlined, selected: Icons.hotel, label: 'Khách sạn'),
  (icon: Icons.bed_outlined, selected: Icons.bed, label: 'Hạng phòng kênh'),
  (icon: Icons.mail_outlined, selected: Icons.mail, label: 'Thư đến'),
  (
    icon: Icons.alternate_email_outlined,
    selected: Icons.alternate_email,
    label: 'Người gửi kênh',
  ),
  (icon: Icons.history_outlined, selected: Icons.history, label: 'Nhật ký'),
];

/// Khung sau khi đăng nhập: thanh bên có chữ (màn hẹp: ngăn kéo), tên người
/// quản trị và nút đăng xuất.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.auth, required this.api});

  final AuthController auth;
  final AdminApi api;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  /// Đang hỏi hoặc đang đăng xuất: không gửi lệnh đăng xuất lần thứ hai.
  bool _confirmingLogout = false;
  bool _loggingOut = false;

  /// Đổi bề rộng cửa sổ không dựng lại màn đang mở (giữ dữ liệu, ô đang gõ).
  final _content = GlobalKey();

  /// Đăng xuất thu hồi token: muốn vào lại phải cấp token mới trên máy chủ.
  Future<void> _logout() async {
    if (_confirmingLogout) return;
    _confirmingLogout = true;
    final ok = await confirmAction(
      context,
      title: 'Đăng xuất?',
      message:
          'Token này sẽ bị thu hồi. Muốn đăng nhập lại phải cấp token mới '
          'trên máy chủ.',
      action: 'Đăng xuất',
      actionKey: const ValueKey('confirmLogout'),
    );
    if (ok && mounted) {
      setState(() => _loggingOut = true);
      await widget.auth.logout();
    }
    _confirmingLogout = false;
    if (mounted && _loggingOut) setState(() => _loggingOut = false);
  }

  /// Ngăn kéo của Scaffold luôn trượt, nên khi giảm chuyển động thì mở menu
  /// bằng hộp thoại không hiệu ứng.
  void _openStillMenu(String? who) => showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: Duration.zero,
    pageBuilder: (dialog, _, _) => Align(
      alignment: Alignment.centerLeft,
      child: Drawer(
        child: SafeArea(
          child: _menu(who: who, onSelected: () => Navigator.pop(dialog)),
        ),
      ),
    ),
  );

  Widget _screen() => switch (_index) {
    0 => SettingsScreen(api: widget.api),
    1 => AreasScreen(api: widget.api),
    2 => ChannelsScreen(api: widget.api),
    3 => ChannelTermsScreen(api: widget.api),
    4 => UnblockScreen(api: widget.api),
    5 => HotelsScreen(api: widget.api),
    6 => ChannelRoomMapScreen(api: widget.api),
    7 => InboundEmailsScreen(api: widget.api),
    8 => ChannelSendersScreen(api: widget.api),
    _ => AuditLogScreen(api: widget.api),
  };

  Widget _menu({required String? who, VoidCallback? onSelected}) =>
      SingleChildScrollView(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (who != null)
              Padding(padding: const EdgeInsets.all(16), child: Text(who)),
            for (final (i, section) in _sections.indexed)
              ListTile(
                selected: i == _index,
                selectedTileColor: Theme.of(context)
                    .colorScheme
                    .secondaryContainer,
                shape: const StadiumBorder(),
                leading: Icon(i == _index ? section.selected : section.icon),
                title: Text(section.label),
                onTap: () {
                  onSelected?.call();
                  setState(() => _index = i);
                },
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final admin = widget.auth.admin;
    final who = admin == null ? null : '${admin.displayName} (${admin.code})';
    final wide = MediaQuery.sizeOf(context).width >= wideBreakpoint;
    final content = KeyedSubtree(
      key: _content,
      child: _FadeIn(key: ValueKey(_index), child: _screen()),
    );
    final still = !wide && MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      appBar: AppBar(
        leading: still
            ? IconButton(
                key: const ValueKey('stillMenu'),
                tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
                icon: const Icon(Icons.menu),
                onPressed: () => _openStillMenu(who),
              )
            : null,
        title: const Text('Quản trị hệ thống'),
        actions: [
          if (wide && who != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(child: Text(who)),
            ),
          IconButton(
            key: const ValueKey('logout'),
            tooltip: 'Đăng xuất',
            icon: const Icon(Icons.logout),
            onPressed: _loggingOut ? null : _logout,
          ),
        ],
      ),
      drawer: wide || still
          ? null
          : Drawer(
              child: SafeArea(
                child: Builder(
                  builder: (context) => _menu(
                    who: who,
                    onSelected: () => Scaffold.of(context).closeDrawer(),
                  ),
                ),
              ),
            ),
      body: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 240,
                  child: Material(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    child: _menu(who: null),
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: content),
              ],
            )
          : content,
    );
  }
}

/// Màn mới hiện dần; bật giảm chuyển động thì hiện ngay.
class _FadeIn extends StatefulWidget {
  const _FadeIn({super.key, required this.child});

  final Widget child;

  @override
  State<_FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<_FadeIn> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  late final _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else if (_controller.status == AnimationStatus.dismissed) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}
