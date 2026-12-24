import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import 'external_link_button.dart';

/// Nút gọi khách sạn. Khách sạn chưa có số thì không hiện gì.
class HotelCall extends StatelessWidget {
  const HotelCall(this.place, {super.key});

  final HotelPlace place;

  @override
  Widget build(BuildContext context) {
    final phone = place.phone;
    if (phone == null) return const SizedBox.shrink();
    return ExternalLinkButton(
      key: const Key('hotel-call'),
      url: Uri(scheme: 'tel', path: phone),
      icon: Icons.call_outlined,
      label: 'Gọi khách sạn',
      failure: 'Không mở được trình gọi điện. Số khách sạn: $phone',
      copyText: phone,
      copyLabel: 'Chép số',
    );
  }
}
