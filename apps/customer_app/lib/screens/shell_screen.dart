import 'package:material_ui/material_ui.dart';

import '../ui/app_scope.dart';
import '../ui/intro_sheet.dart';
import 'bookings_screen.dart';
import 'home_screen.dart';

class ShellScreen extends StatefulWidget {
  const ShellScreen({super.key});

  /// Vị trí tab "Đơn của tôi".
  static const bookingsTab = 1;

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> {
  bool _introChecked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_introChecked) return;
    _introChecked = true;
    final store = AppScope.of(context).introStore;
    if (store == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showIntroOnce(context, store);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tab = AppScope.of(context).tabIndex;
    return ValueListenableBuilder<int>(
      valueListenable: tab,
      builder: (context, index, _) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: IndexedStack(
            index: index,
            children: [
              // Tab khuất thì hiệu ứng và băng thông tin dừng.
              TickerMode(enabled: index == 0, child: const HomeScreen()),
              const BookingsScreen(),
            ],
          ),
        ),
        // Vạch mảnh tách thanh đáy khỏi nội dung cuộn, thay cho bóng.
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(),
            NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (i) => tab.value = i,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.search),
                  label: 'Tìm phòng',
                ),
                NavigationDestination(
                  icon: Icon(Icons.receipt_long_outlined),
                  selectedIcon: Icon(Icons.receipt_long),
                  label: 'Đơn của tôi',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
