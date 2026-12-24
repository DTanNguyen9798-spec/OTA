import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/session.dart';
import 'areas_screen.dart';
import 'audit_log_screen.dart';
import 'channel_room_map_screen.dart';
import 'channel_senders_screen.dart';
import 'channel_terms_screen.dart';
import 'channels_screen.dart';
import 'hotels_screen.dart';
import 'inbound_emails_screen.dart';
import 'settings_screen.dart';
import 'unblock_screen.dart';

/// Khung sau khi đăng nhập: menu trái (Cài đặt, Khu vực, Kênh, Điều khoản kênh,
/// Mở chặn, Khách sạn, Hạng phòng kênh, Thư đến, Người gửi kênh, Nhật ký), tên
/// người quản trị và nút đăng xuất.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.auth, required this.api});

  final AuthController auth;
  final AdminApi api;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final admin = widget.auth.admin;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Quản trị hệ thống'),
        actions: [
          if (admin != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: Text('${admin.displayName} (${admin.code})'),
              ),
            ),
          IconButton(
            key: const ValueKey('logout'),
            tooltip: 'Đăng xuất',
            icon: const Icon(Icons.logout),
            onPressed: widget.auth.logout,
          ),
        ],
      ),
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _index,
            labelType: NavigationRailLabelType.all,
            // Nhiều mục hơn chiều cao cửa sổ thấp.
            scrollable: true,
            onDestinationSelected: (i) => setState(() => _index = i),
            destinations: const [
              NavigationRailDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: Text('Cài đặt'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.map_outlined),
                selectedIcon: Icon(Icons.map),
                label: Text('Khu vực'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.hub_outlined),
                selectedIcon: Icon(Icons.hub),
                label: Text('Kênh'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.receipt_long_outlined),
                selectedIcon: Icon(Icons.receipt_long),
                label: Text('Điều khoản kênh'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.lock_open_outlined),
                selectedIcon: Icon(Icons.lock_open),
                label: Text('Mở chặn'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.hotel_outlined),
                selectedIcon: Icon(Icons.hotel),
                label: Text('Khách sạn'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.bed_outlined),
                selectedIcon: Icon(Icons.bed),
                label: Text('Hạng phòng kênh'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.mail_outlined),
                selectedIcon: Icon(Icons.mail),
                label: Text('Thư đến'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.alternate_email_outlined),
                selectedIcon: Icon(Icons.alternate_email),
                label: Text('Người gửi kênh'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.history_outlined),
                selectedIcon: Icon(Icons.history),
                label: Text('Nhật ký'),
              ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: switch (_index) {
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
            },
          ),
        ],
      ),
    );
  }
}
