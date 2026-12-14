import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';
import 'booking_detail.dart';
import 'desk_action.dart';
import 'format.dart';

Future<void> showWalkInDialog(
  BuildContext context,
  FrontDeskStore store,
  Room room,
) => showDialog<void>(
  context: context,
  builder: (_) => ListenableBuilder(
    listenable: store,
    builder: (_, _) => _WalkInDialog(store: store, room: room),
  ),
);

class _WalkInDialog extends StatefulWidget {
  const _WalkInDialog({required this.store, required this.room});

  final FrontDeskStore store;
  final Room room;

  @override
  State<_WalkInDialog> createState() => _WalkInDialogState();
}

class _WalkInDialogState extends State<_WalkInDialog> {
  StayType _type = StayType.hour;
  int _hours = 2;
  final _nickname = TextEditingController();

  @override
  void dispose() {
    _nickname.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final room = widget.room;
    final next = store.nextStay(room);
    final end = store.walkInEnd(_type, hours: _hours);

    return AlertDialog(
      title: Text('Khách vãng lai · ${room.code} ${room.type.label}'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              if (next != null)
                TextButton(
                  onPressed: () {
                    final booking = store.bookingOf(next);
                    final navigator = Navigator.of(context);
                    navigator.pop();
                    showBookingDetail(navigator.context, store, booking.id);
                  },
                  child: Text(
                    'Phòng có khách lúc '
                    '${formatMoment(next.startsAt, store.now)} · xem đơn',
                  ),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final type in StayType.values)
                    ChoiceChip(
                      showCheckmark: false,
                      label: Text(type.label),
                      selected: _type == type,
                      onSelected: (_) => setState(() => _type = type),
                    ),
                ],
              ),
              if (_type == StayType.hour)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final hours in const [1, 2, 3, 4, 6])
                      ChoiceChip(
                        showCheckmark: false,
                        label: Text('$hours giờ'),
                        selected: _hours == hours,
                        onSelected: (_) => setState(() => _hours = hours),
                      ),
                  ],
                ),
              Text('Trả phòng lúc ${formatMoment(end, store.now)}'),
              TextField(
                key: const ValueKey('nickname'),
                controller: _nickname,
                maxLength: 50,
                decoration: const InputDecoration(
                  labelText: 'Biệt danh (không bắt buộc)',
                  helperText: 'Không ghi họ tên, số điện thoại',
                  border: OutlineInputBorder(),
                ),
              ),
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
          key: const ValueKey('walk-in'),
          onPressed: store.busy
              ? null
              : () async {
                  final navigator = Navigator.of(context);
                  final route = ModalRoute.of(context)!;
                  final ok = await runDeskAction(
                    context,
                    () => store.walkIn(
                      room,
                      stayType: _type,
                      hours: _hours,
                      nickname: _nickname.text,
                    ),
                  );
                  // Chỉ đóng đúng hộp thoại này, nếu nó còn mở.
                  if (ok && route.isActive) navigator.removeRoute(route);
                },
          child: const Text('Nhận phòng'),
        ),
      ],
    );
  }
}
