import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/clock.dart';
import 'data/fake_booking_repository.dart';

void main() {
  runApp(
    CustomerApp(
      // Bản giả: sau này thay bằng repository nối API.
      repository: FakeBookingRepository(
        clock: systemClock,
        latency: const Duration(milliseconds: 250),
      ),
      clock: systemClock,
    ),
  );
}
