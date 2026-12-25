import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../domain/stay_window.dart';
import 'format.dart';
import 'motion.dart';
import 'widgets.dart';

/// Mở bảng chọn khung giờ. Trả về khung mới, hoặc null nếu đóng.
Future<StayWindow?> showStayPicker(
  BuildContext context, {
  required StayWindow initial,
  required DateTime now,
  required BookingRules rules,
}) {
  return showModalBottomSheet<StayWindow>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: sheetAnimation(context),
    builder: (_) => StayPickerSheet(initial: initial, now: now, rules: rules),
  );
}

/// Mở và đóng tấm trượt theo nhịp chung; tắt hiệu ứng thì hiện ngay.
AnimationStyle sheetAnimation(BuildContext context) => reduceMotion(context)
    ? AnimationStyle.noAnimation
    : const AnimationStyle(
        duration: Motion.page,
        reverseDuration: Motion.pageExit,
      );

/// Buổi trong ngày để chia lưới giờ vào: giờ [from] đến trước giờ [to].
class _DayPart {
  const _DayPart(this.label, this.from, this.to);

  final String label;
  final int from;
  final int to;

  bool has(int minute) => minute >= from * 60 && minute < to * 60;
}

/// Phủ đủ 24 giờ, xếp theo thời gian trong ngày.
const _dayParts = [
  _DayPart('Đêm', 0, 5),
  _DayPart('Sáng', 5, 12),
  _DayPart('Chiều', 12, 18),
  _DayPart('Tối', 18, 24),
];

class StayPickerSheet extends StatefulWidget {
  const StayPickerSheet({
    super.key,
    required this.initial,
    required this.now,
    required this.rules,
  });

  final StayWindow initial;
  final DateTime now;
  final BookingRules rules;

  @override
  State<StayPickerSheet> createState() => _StayPickerSheetState();
}

class _StayPickerSheetState extends State<StayPickerSheet> {
  late StayType _type;
  late DateTime _date;
  late int _startMinute;
  late int _hours;

  /// Cuộn hàng "Số giờ" tới số đang chọn khi mở bảng.
  final _hourScroll = ScrollController();

  /// Bề ngang một ô giờ cộng khoảng cách, và số ô hiện đủ.
  double _hourPitch = 0;
  int _wholeHours = 0;

  DateTime get _today => dateOnly(widget.now);

  DateTime get _yesterday =>
      DateTime.utc(_today.year, _today.month, _today.day - 1);

  List<DateTime> get _dates => [
    // Sau nửa đêm: đêm đang diễn ra vẫn đặt được.
    if (_type != StayType.hour && _dateUsable(_yesterday, _type)) _yesterday,
    for (var i = 0; i < widget.rules.bookableDays; i++)
      DateTime.utc(_today.year, _today.month, _today.day + i),
  ];

  @override
  void initState() {
    super.initState();
    // Giờ vào đã qua thì chọn sẵn giờ kế tiếp. Hết giờ đặt được thì giữ ngày cũ để ô chọn
    // báo hết giờ.
    final fresh = refreshWindow(
      widget.initial,
      widget.now,
      rules: widget.rules,
    );
    final w = isBookableWindow(fresh, widget.now, rules: widget.rules)
        ? fresh
        : widget.initial;
    _type = w.type;
    _date = w.type == StayType.hour ? dateOnly(w.start) : nightDateOf(w.start);
    _startMinute = w.start.hour * 60 + w.start.minute;
    _hours = w.type == StayType.hour ? min(w.hours, widget.rules.maxHours) : 2;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_hourScroll.hasClients) return;
      // Cuộn trọn từng ô để mép phải luôn là nửa ô, không phải mẩu viền.
      final steps = max(0, _hours - minHours - _wholeHours + 1);
      _hourScroll.jumpTo(
        min(steps * _hourPitch, _hourScroll.position.maxScrollExtent),
      );
    });
  }

  @override
  void dispose() {
    _hourScroll.dispose();
    super.dispose();
  }

  /// Ngày còn chọn được cho loại ở hiện tại.
  bool _dateUsable(DateTime date, StayType type) => switch (type) {
    StayType.hour => hourlyStartMinutes(date, widget.now).isNotEmpty,
    StayType.night => isBookableWindow(
      nightWindow(date, now: widget.now),
      widget.now,
      rules: widget.rules,
    ),
    StayType.day => isBookableWindow(
      dayWindow(date, now: widget.now, rules: widget.rules),
      widget.now,
      rules: widget.rules,
    ),
  };

  void _selectType(StayType type) {
    setState(() {
      _type = type;
      // Đổi sang qua đêm lúc 1 giờ sáng thì chọn đêm đang diễn ra.
      if (!_dateUsable(_date, type) ||
          (type != StayType.hour && _date == _today)) {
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
    if (_type != StayType.hour) return;
    final starts = hourlyStartMinutes(_date, widget.now);
    if (starts.isNotEmpty && !starts.contains(_startMinute)) {
      _startMinute = starts.first;
    }
  }

  StayWindow get _window => switch (_type) {
    StayType.hour => hourlyWindow(
      date: _date,
      startMinute: _startMinute,
      hours: _hours,
    ),
    StayType.night => nightWindow(_date, now: widget.now),
    StayType.day => dayWindow(_date, now: widget.now, rules: widget.rules),
  };

  /// Một hàng cuộn ngang. Không đủ chỗ cho mọi ô thì ô ở mép ló đúng một nửa.
  Widget _hourRow(double rowWidth) {
    const gap = 8.0;
    final max = widget.rules.maxHours;
    final count = max - minHours + 1;
    final t = Theme.of(context);
    final text = TextPainter(
      text: TextSpan(
        text: '$max giờ',
        style: t.textTheme.labelLarge?.merge(t.chipTheme.labelStyle),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final minWidth = text.width + 24;
    text.dispose();

    final double width;
    if (count * (minWidth + gap) - gap <= rowWidth) {
      _wholeHours = count;
      width = (rowWidth - gap * (count - 1)) / count;
    } else {
      final fit = ((rowWidth - minWidth / 2) / (minWidth + gap)).floor();
      _wholeHours = fit < 1 ? 1 : fit;
      width = (rowWidth - gap * _wholeHours) / (_wholeHours + 0.5);
    }
    _hourPitch = width + gap;

    return SingleChildScrollView(
      key: const Key('hour-row'),
      controller: _hourScroll,
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var h = minHours; h <= max; h++) ...[
            if (h > minHours) const SizedBox(width: gap),
            SizedBox(
              width: width,
              child: ChoiceChip(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
                labelPadding: EdgeInsets.zero,
                label: SizedBox(
                  width: double.infinity,
                  child: Text('$h giờ', textAlign: TextAlign.center),
                ),
                selected: h == _hours,
                onSelected: (_) => setState(() => _hours = h),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final window = _window;
    final valid = isBookableWindow(window, widget.now, rules: widget.rules);
    final starts = hourlyStartMinutes(_date, widget.now);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final stacked = MediaQuery.sizeOf(context).width < 360 || scale > 1.15;
    // Chữ rất to thì 3 cột để giờ không bị cắt.
    final columns = scale > 1.5 ? 3 : 4;
    final endDays = dateOnly(window.end)
        .difference(dateOnly(window.start))
        .inDays;
    final summary = Semantics(
      label: valid
          ? '${formatWindow(window, widget.now)}, '
                'thời lượng ${formatUnit(window)}'
          : null,
      excludeSemantics: valid,
      child: Text(
        valid
            ? 'Nhận ${formatTime(window.start)} → '
                  'Trả ${formatTime(window.end)}'
                  '${endDays > 0 ? ' hôm sau' : ''}'
            : 'Chưa có khung giờ hợp lệ',
        key: const Key('stay-summary'),
        textAlign: stacked ? TextAlign.center : TextAlign.start,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
    );
    final apply = FilledButton(
      style: FilledButton.styleFrom(minimumSize: const Size(128, 54)),
      // Bấm hai lần không đóng luôn màn phía dưới.
      onPressed: valid
          ? () {
              if (ModalRoute.of(context)?.isCurrent ?? true) {
                Navigator.pop(context, window);
              }
            }
          : null,
      child: const Text('Áp dụng'),
    );

    // Nút "Áp dụng" không nằm dưới thanh home của máy.
    return SafeArea(
      top: false,
      // Cao cố định: đổi loại ở thì mép trên của tấm không nhảy.
      child: SizedBox(
        key: const Key('stay-picker'),
        height: MediaQuery.sizeOf(context).height * 0.92,
        child: Column(
          children: [
            Expanded(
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
                            label: Text(
                              d == _yesterday
                                  ? 'Vào ngay'
                                  : formatDay(d, widget.now),
                            ),
                            selected: d == _date,
                            onSelected: _dateUsable(d, _type)
                                ? (_) => _selectDate(d)
                                : null,
                          ),
                      ],
                    ),
                    if (_type == StayType.hour) ...[
                      const SizedBox(height: 20),
                      Text('Số giờ', style: t.textTheme.titleSmall),
                      const SizedBox(height: 8),
                      LayoutBuilder(
                        builder: (context, box) => _hourRow(box.maxWidth),
                      ),
                      const SizedBox(height: 20),
                      Text('Giờ vào', style: t.textTheme.titleSmall),
                      const SizedBox(height: 4),
                      Text(
                        'Mỗi bước 30 phút, không chọn được giờ đã qua.',
                        style: TextStyle(
                          color: c.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (starts.isEmpty)
                        Text(
                          'Hôm nay không còn giờ vào, hãy chọn ngày khác.',
                          style: TextStyle(color: c.error),
                        )
                      else
                        for (final part in _dayParts)
                          if (starts.any(part.has)) ...[
                            Padding(
                              padding: const EdgeInsets.only(top: 4, bottom: 4),
                              child: Text(
                                part.label,
                                style: TextStyle(
                                  color: c.onSurfaceVariant,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            LayoutBuilder(
                              builder: (context, box) {
                                final width =
                                    ((box.maxWidth - 8 * (columns - 1)) /
                                            columns)
                                        .floorToDouble();
                                return Wrap(
                                  key: Key('starts-${part.label}'),
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final m in starts.where(part.has))
                                      SizedBox(
                                        width: width,
                                        child: ChoiceChip(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 2,
                                            vertical: 8,
                                          ),
                                          labelPadding: EdgeInsets.zero,
                                          // Phủ hết bề ngang để giờ nằm giữa ô.
                                          label: SizedBox(
                                            width: double.infinity,
                                            child: Text(
                                              formatMinuteOfDay(m),
                                              textAlign: TextAlign.center,
                                            ),
                                          ),
                                          selected: m == _startMinute,
                                          onSelected: (_) =>
                                              setState(() => _startMinute = m),
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ],
                    ] else ...[
                      const SizedBox(height: 20),
                      Pill(
                        'Vào ${formatTime(window.start)}, '
                        'ra ${formatTime(window.end)}',
                        icon: Icons.schedule,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: stacked
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [summary, const SizedBox(height: 10), apply],
                    )
                  : Row(
                      children: [
                        Expanded(child: summary),
                        const SizedBox(width: 12),
                        apply,
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
