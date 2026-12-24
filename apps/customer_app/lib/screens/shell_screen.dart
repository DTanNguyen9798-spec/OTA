import 'package:material_ui/material_ui.dart';

import '../ui/app_scope.dart';
import 'bookings_screen.dart';
import 'home_screen.dart';

class ShellScreen extends StatelessWidget {
  const ShellScreen({super.key});

  /// Vị trí tab "Đơn của tôi".
  static const bookingsTab = 1;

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
            children: const [HomeScreen(), BookingsScreen()],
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
