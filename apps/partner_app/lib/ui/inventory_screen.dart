import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/hotel_time.dart';
import '../data/models.dart';

/// Lưới tồn phòng theo nửa giờ: mỗi hạng một hàng, mỗi ô là 30 phút. Máy chủ tính
/// số liệu; màn này chỉ vẽ và cho bấm ô để xem vì sao không bán được.
class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key, required this.store});

  final FrontDeskStore store;

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  static const _days = 7;
  static const _cell = 14.0;
  static const _labelWidth = 112.0;

  int _dayIndex = 0;
  late Future<List<RoomTypeInventory>> _load;

  @override
  void initState() {
    super.initState();
    _load = _fetch();
  }

  /// Ngày được dựng bằng DateTime.utc vì `hotelInstant` chỉ nhận giờ UTC.
  Future<List<RoomTypeInventory>> _fetch() {
    final wall = _wall;
    final start = DateTime.utc(wall.year, wall.month, wall.day + _dayIndex);
    final end = DateTime.utc(wall.year, wall.month, wall.day + _dayIndex + 1);
    return widget.store.inventory(start, end);
  }

  void _select(int index) => setState(() {
    _dayIndex = index;
    _load = _fetch();
  });

  /// Giờ khách sạn bây giờ. Mọi ngày và so sánh "đã qua" đều theo giờ này, không theo máy.
  DateTime get _wall => toHotelTime(widget.store.now);

  String _dayLabel(int index) {
    final wall = _wall;
    final day = DateTime.utc(wall.year, wall.month, wall.day + index);
    final date =
        '${day.day.toString().padLeft(2, '0')}/'
        '${day.month.toString().padLeft(2, '0')}';
    return index == 0 ? 'Hôm nay $date' : date;
  }

  /// Màu ô: block đã qua mờ đi; còn lại theo thứ tự kín, giữ, đã đặt, còn trống.
  /// Khoá trên app Khách không nằm trong số này (máy chủ không ghi vào `blocked`).
  static Color _fill(RoomTypeInventory c, ColorScheme s, DateTime now) {
    if (!c.blockStart.add(const Duration(minutes: 30)).isAfter(now)) {
      return s.surfaceContainer;
    }
    if (c.sellable == 0) return s.errorContainer;
    if (c.held > 0) return s.tertiaryContainer;
    if (c.booked + c.overstay > 0) return s.surfaceContainerHighest;
    return s.primaryContainer;
  }

  static const _legend = [
    ('Còn bán', 0),
    ('Đã đặt', 1),
    ('Đang giữ', 2),
    ('Kín', 3),
    ('Đã qua', 4),
  ];

  Color _legendColor(int kind, ColorScheme s) => switch (kind) {
    0 => s.primaryContainer,
    1 => s.surfaceContainerHighest,
    2 => s.tertiaryContainer,
    3 => s.errorContainer,
    _ => s.surfaceContainer,
  };

  static String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  void _showCell(RoomTypeInventory c) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${c.code} · ${_clock(c.blockStart)}'),
        content: Text(
          'Còn bán: ${c.sellable} / ${c.total} phòng\n'
          'Đã đặt: ${c.booked}\n'
          'Đang giữ (chờ xác nhận): ${c.held}\n'
          'Khách quá giờ còn ở: ${c.overstay}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Lưới tồn phòng')),
      body: Column(
        children: [
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                for (var i = 0; i < _days; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: ValueKey('inv-day-$i'),
                      label: Text(_dayLabel(i)),
                      selected: _dayIndex == i,
                      onSelected: (_) => _select(i),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final (label, kind) in _legend)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: _legendColor(kind, scheme),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(label, style: const TextStyle(fontSize: 12)),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: FutureBuilder<List<RoomTypeInventory>>(
              future: _load,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          snapshot.error is FrontDeskException
                              ? (snapshot.error! as FrontDeskException).message
                              : 'Không tải được lưới tồn phòng',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: () => _select(_dayIndex),
                          child: const Text('Thử lại'),
                        ),
                      ],
                    ),
                  );
                }
                return _grid(snapshot.data ?? const [], scheme, _wall);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _grid(
    List<RoomTypeInventory> cells,
    ColorScheme scheme,
    DateTime now,
  ) {
    if (cells.isEmpty) {
      return const Center(child: Text('Chưa có hạng phòng nào'));
    }
    final byType = <String, List<RoomTypeInventory>>{};
    for (final c in cells) {
      byType.putIfAbsent(c.roomTypeId, () => []).add(c);
    }
    final axis = byType.values.first;
    return SingleChildScrollView(
      scrollDirection: Axis.vertical,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const SizedBox(width: _labelWidth),
                for (final c in axis)
                  SizedBox(
                    width: _cell,
                    child:
                        c.blockStart.minute == 0 && c.blockStart.hour % 2 == 0
                        ? Text(
                            '${c.blockStart.hour}h',
                            style: const TextStyle(fontSize: 10),
                            overflow: TextOverflow.visible,
                            softWrap: false,
                          )
                        : null,
                  ),
              ],
            ),
            for (final rows in byType.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: _labelWidth,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Text(
                          rows.first.code,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    for (var i = 0; i < rows.length; i++)
                      GestureDetector(
                        key: ValueKey('inv-${rows.first.code}-$i'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _showCell(rows[i]),
                        child: Container(
                          width: _cell - 2,
                          height: 28,
                          margin: const EdgeInsets.only(right: 2),
                          decoration: BoxDecoration(
                            color: _fill(rows[i], scheme, now),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
