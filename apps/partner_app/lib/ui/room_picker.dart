import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';

enum PickPurpose {
  checkIn('Check-in vào phòng nào?', 'Check-in'),
  assign('Xếp phòng', 'Xếp phòng'),
  move('Chuyển sang phòng nào?', 'Chuyển');

  const PickPurpose(this.title, this.action);
  final String title;
  final String action;
}

/// Hộp chọn phòng, trả về [Room] đã chọn.
class RoomPicker extends StatefulWidget {
  const RoomPicker({
    super.key,
    required this.store,
    required this.stay,
    required this.purpose,
  });

  final FrontDeskStore store;
  final Stay stay;
  final PickPurpose purpose;

  @override
  State<RoomPicker> createState() => _RoomPickerState();
}

class _RoomPickerState extends State<RoomPicker> {
  late final List<Room> _rooms = widget.store.roomsFor(
    widget.stay,
    forCheckIn: widget.purpose != PickPurpose.assign,
  );

  /// Phòng đã xếp từ trước, nếu giờ vẫn vào được. Không tự chọn hộ phòng khác.
  late final Room? _assigned = _rooms
      .where((r) => r.id == widget.stay.roomId)
      .firstOrNull;
  late Room? _selected = _assigned;

  /// Phòng khách cùng tên đang hoặc sắp ở. Chỉ đánh dấu, không chọn hộ.
  Set<String> _suggested = const {};

  @override
  void initState() {
    super.initState();
    if (widget.purpose != PickPurpose.move) _loadSuggestions();
  }

  Future<void> _loadSuggestions() async {
    final ids = await widget.store.suggestedRoomIds(
      widget.stay,
      forCheckIn: widget.purpose != PickPurpose.assign,
    );
    if (mounted && ids.isNotEmpty) setState(() => _suggested = ids);
  }

  @override
  Widget build(BuildContext context) {
    final type = widget.stay.type;
    final assignedCode = widget.stay.roomCode;
    final sameType = _rooms.where((r) => r.type == type).toList();
    final suggestedCodes = [
      for (final room in _rooms)
        if (_suggested.contains(room.id)) room.code,
    ];
    final otherType = _rooms.where((r) => r.type != type).toList();
    final action = widget.purpose.action;

    return AlertDialog(
      title: Text(widget.purpose.title),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (widget.purpose != PickPurpose.move &&
                  assignedCode != null &&
                  _assigned == null)
                Text('Phòng $assignedCode đã xếp hiện chưa vào được.'),
              if (suggestedCodes.isNotEmpty)
                Text(
                  'Gợi ý: ${suggestedCodes.join(', ')} '
                  '(khách cùng tên đang hoặc sắp ở). Kiểm tra lại trước khi chọn.',
                  key: const ValueKey('room-suggestion'),
                ),
              Text('Hạng ${type.label}'),
              if (sameType.isEmpty)
                const Text('Hết phòng trống trong khung giờ này')
              else
                _chips(sameType),
              if (otherType.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('Khác hạng đã đặt'),
                _chips(otherType),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Quay lại'),
        ),
        FilledButton(
          key: const ValueKey('pick-room'),
          onPressed: _selected == null
              ? null
              : () => Navigator.pop(context, _selected),
          child: Text(
            _selected == null ? action : '$action ${_selected!.code}',
          ),
        ),
      ],
    );
  }

  Widget _chips(List<Room> rooms) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final room in rooms)
        ChoiceChip(
          key: ValueKey('pick-${room.code}'),
          showCheckmark: false,
          avatar: _suggested.contains(room.id)
              ? const Icon(Icons.star, size: 18)
              : null,
          label: Text(
            room.type == widget.stay.type
                ? room.code
                : '${room.code} ${room.type.label}',
          ),
          selected: _selected == room,
          onSelected: (_) => setState(() => _selected = room),
        ),
    ],
  );
}
