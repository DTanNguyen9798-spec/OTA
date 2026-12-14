import 'package:material_ui/material_ui.dart';

import 'alarm/alarm.dart';
import 'data/demo_data.dart';
import 'data/front_desk_store.dart';
import 'ui/home_shell.dart';
import 'ui/theme.dart';

void main() {
  runApp(
    PartnerApp(
      store: FrontDeskStore(
        rooms: demoRooms,
        bookings: demoBookings(DateTime.now()),
      ),
    ),
  );
}

class PartnerApp extends StatelessWidget {
  const PartnerApp({super.key, required this.store, this.ring = playAlarm});

  final FrontDeskStore store;
  final void Function() ring;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Lễ tân',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    home: HomeShell(store: store, ring: ring),
  );
}
