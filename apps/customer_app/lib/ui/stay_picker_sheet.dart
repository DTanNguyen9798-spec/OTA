import 'package:material_ui/material_ui.dart';

import '../domain/stay_window.dart';
import 'format.dart';
import 'widgets.dart';

/// Mở bảng chọn khung giờ. Trả về khung mới, hoặc null nếu đóng.
Future<StayWindow?> showStayPicker(
  BuildContext context, {
  required StayWindow initial,
  required DateTime now,
}) {
  return showModalBottomSheet<StayWindow>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => StayPickerSheet(initial: initial, now: now),
  );
}

class StayPickerSheet extends StatefulWidget {
  const StayPickerSheet({super.key, required this.initial, required this.now});

  final StayWindow initial;
  final DateTime now;

  @override
  State<StayPickerSheet> createState() => _StayPickerSheetState();
}

class _StayPickerSheetState extends State<StayPickerSheet> {
  late StayType _type;
  late DateTime _date;
  late int _startMinute;
  late int _hours;

  DateTime get _today => dateOnly(widget.now);

  List<DateTime> get _dates => [
    for (var i = 0; i < bookableDays; i++)
      DateTime(_today.year, _today.month, _today.day + i),
  ];

  @override
  void initState() {
    super.initState();
    final w = widget.initial;
    _type = w.type;
    _date = dateOnly(w.start);
    _startMinute = w.start.hour * 60 + w.start.minute;
    _hours = w.type == StayType.hourly ? w.hours : 2;
  }

  /// Ngày còn chọn được cho loại ở hiện tại.
  bool _dateUsable(DateTime date, StayType type) => switch (type) {
    StayType.hourly => hourlyStartMinutes(date, widget.now).isNotEmpty,
    StayType.night => isBookableWindow(nightWindow(date), widget.now),
    StayType.day => isBookableWindow(dayWindow(date), widget.now),
  };

  void _selectType(StayType type) {
    setState(() {
      _type = type;
      if (!_dateUsable(_date, type)) {
        _date = _dates.firstWhere(
          (d) => _dateUsable(d, type),
          orElse: () => _dates.last,
        );
      }
      _fixStart();
    });
  }

  void _selectDate(DateTime date) {
    setState(() {
      _date = date;
      _fixStart();
    });
  }

  /// Giữ giờ vào cũ nếu còn hợp lệ, không thì lấy giờ sớm nhất còn lại.
  void _fixStart() {
    if (_type != StayType.hourly) return;
    final starts = hourlyStartMinutes(_date, widget.now);
    if (starts.isNotEmpty && !starts.contains(_startMinute)) {
      _startMinute = starts.first;
    }
  }

  StayWindow get _window => switch (_type) {
    StayType.hourly => hourlyWindow(
      date: _date,
      startMinute: _startMinute,
      hours: _hours,
    ),
    StayType.night => nightWindow(_date),
    StayType.day => dayWindow(_date),
  };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final window = _window;
    final valid = isBookableWindow(window, widget.now);
    final starts = hourlyStartMinutes(_date, widget.now);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.92,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Chọn khung giờ', style: t.textTheme.titleLarge),
                  const SizedBox(height: 16),
                  ChoiceRow(
                    tiles: [
                      for (final type in StayType.values)
                        ChoiceTile(
                          title: type.label,
                          subtitle: type.hint,
                          selected: _type == type,
                          onTap: () => _selectType(type),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Text('Ngày', style: t.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final d in _dates)
                        ChoiceChip(
                          label: Text(formatDay(d, widget.now)),
                          selected: d == _date,
                          onSelected: _dateUsable(d, _type)
                              ? (_) => _selectDate(d)
                              : null,
                        ),
                    ],
                  ),
                  if (_type == StayType.hourly) ...[
                    const SizedBox(height: 20),
                    Text('Giờ vào', style: t.textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(
                      'Mỗi bước 30 phút, không chọn được giờ đã qua.',
                      style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    if (starts.isEmpty)
                      Text(
                        'Hôm nay không còn giờ vào, hãy chọn ngày khác.',
                        style: TextStyle(color: c.error),
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final m in starts)
                            ChoiceChip(
                              label: Text(formatMinuteOfDay(m)),
                              selected: m == _startMinute,
                              onSelected: (_) =>
                                  setState(() => _startMinute = m),
                            ),
                        ],
                      ),
                    const SizedBox(height: 20),
                    Text('Số giờ', style: t.textTheme.titleSmall),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var h = minHours; h <= maxHours; h++)
                          ChoiceChip(
                            label: Text('$h giờ'),
                            selected: h == _hours,
                            onSelected: (_) => setState(() => _hours = h),
                          ),
                      ],
                    ),
                  ] else ...[
                    const SizedBox(height: 20),
                    Pill(
                      _type == StayType.night
                          ? 'Cố định: vào 22:00, ra 12:00 hôm sau'
                          : 'Cố định: vào 14:00, ra 12:00 hôm sau',
                      icon: Icons.schedule,
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  valid
                      ? formatWindow(window, widget.now)
                      : 'Chưa có khung giờ hợp lệ',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: valid
                      ? () => Navigator.pop(context, window)
                      : null,
                  child: const Text('Áp dụng'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
