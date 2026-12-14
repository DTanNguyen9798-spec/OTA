import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../alarm/alarm.dart';
import '../data/demo_data.dart';
import '../data/front_desk_store.dart';
import 'booking_list.dart';
import 'new_booking_banner.dart';
import 'room_board.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.store, this.ring = playAlarm});

  final FrontDeskStore store;
  final void Function() ring;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  late final Timer _ticker;
  int _pendingSeconds = 0;

  @override
  void initState() {
    super.initState();
    // Đếm giây chờ của đơn mới và giờ còn lại của từng phòng.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      // Chuông kêu lại mỗi 3 giây tới khi mọi đơn được nhận.
      if (widget.store.newBookings.isEmpty) {
        _pendingSeconds = 0;
      } else if (_pendingSeconds++ % 3 == 0) {
        widget.ring();
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker.cancel();
    super.dispose();
  }

  void _select(int index) => setState(() => _tab = index);

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final wide = MediaQuery.sizeOf(context).width >= 720;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Lễ tân'),
        actions: [
          TextButton.icon(
            key: const ValueKey('demo-booking'),
            onPressed: () => store.receive(demoIncomingBooking(store)),
            icon: const Icon(Icons.add_alert_outlined),
            label: const Text('Tạo đơn giả'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => Column(
          children: [
            NewBookingBanner(store: store),
            Expanded(
              child: Row(
                children: [
                  if (wide)
                    NavigationRail(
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
                      ],
                    ),
                  Expanded(
                    // Giữ nguyên ô tìm và bộ lọc khi đổi tab.
                    child: IndexedStack(
                      index: _tab,
                      children: [
                        RoomBoard(store: store),
                        BookingList(store: store),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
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
              ],
            ),
    );
  }
}
