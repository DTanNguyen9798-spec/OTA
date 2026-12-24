import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import '../ui/app_scope.dart';

/// Địa chỉ khách sạn và nút "Chỉ đường". Không có cả địa chỉ lẫn toạ độ thì không hiện gì.
class HotelDirections extends StatefulWidget {
  const HotelDirections(this.place, {super.key});

  final HotelPlace place;

  @override
  State<HotelDirections> createState() => _HotelDirectionsState();
}

class _HotelDirectionsState extends State<HotelDirections> {
  bool _failed = false;

  Future<void> _open(Uri url) async {
    final open = AppScope.of(context).openUrl;
    setState(() => _failed = false);
    var opened = false;
    try {
      opened = await open(url);
    } catch (_) {
      // Máy không có ứng dụng nhận liên kết: báo như không mở được.
    }
    if (mounted && !opened) setState(() => _failed = true);
  }

  Future<void> _copy(String text) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: text));
    messenger.showSnackBar(const SnackBar(content: Text('Đã chép.')));
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.place.directionsUrl;
    if (url == null) return const SizedBox.shrink();
    final c = Theme.of(context).colorScheme;
    final address = widget.place.address;
    return Column(
      key: const Key('hotel-directions'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (address != null) Text(address),
        TextButton.icon(
          onPressed: () => _open(url),
          icon: const Icon(Icons.directions_outlined, size: 18),
          label: const Text('Chỉ đường'),
        ),
        if (_failed) ...[
          Text('Không mở được bản đồ.', style: TextStyle(color: c.error)),
          TextButton.icon(
            onPressed: () => _copy(address ?? widget.place.coordinates!),
            icon: const Icon(Icons.copy, size: 18),
            label: Text(address != null ? 'Chép địa chỉ' : 'Chép toạ độ'),
          ),
        ],
      ],
    );
  }
}
