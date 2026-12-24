import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import 'external_link_button.dart';

/// Địa chỉ khách sạn và nút "Chỉ đường". Không có cả địa chỉ lẫn toạ độ thì không hiện gì.
class HotelDirections extends StatelessWidget {
  const HotelDirections(this.place, {super.key});

  final HotelPlace place;

  @override
  Widget build(BuildContext context) {
    final url = place.directionsUrl;
    if (url == null) return const SizedBox.shrink();
    final address = place.address;
    return Column(
      key: const Key('hotel-directions'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (address != null) Text(address),
        ExternalLinkButton(
          url: url,
          icon: Icons.directions_outlined,
          label: 'Chỉ đường',
          failure: 'Không mở được bản đồ.',
          copyText: address ?? place.coordinates!,
          copyLabel: address != null ? 'Chép địa chỉ' : 'Chép toạ độ',
        ),
      ],
    );
  }
}
