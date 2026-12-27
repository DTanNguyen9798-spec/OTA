import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/front_desk_store.dart';
import '../data/room_sales_api.dart';
import '../data/room_sales_store.dart';
import 'format.dart';

/// Nhắc người nhập hiểu đúng nghĩa của con số.
const saleCapHint =
    'Nhập số phòng CÒN bán được ngay lúc này, đã trừ khách đang ở và đơn đã có.';

/// Bán trên app Khách: số phòng mở bán theo hạng và khoá tạm từng phòng.
class RoomSalesScreen extends StatefulWidget {
  const RoomSalesScreen({super.key, required this.sales, required this.desk});

  final RoomSalesStore sales;

  /// Lấy danh sách phòng.
  final FrontDeskStore desk;

  @override
  State<RoomSalesScreen> createState() => _RoomSalesScreenState();
}

class _RoomSalesScreenState extends State<RoomSalesScreen> {
  /// `null` là "bây giờ", tính lúc bấm xác nhận.
  DateTime? _from;

  /// `null` là hết hôm nay theo ngày của khách sạn.
  DateTime? _to;

  RoomSalesStore get _sales => widget.sales;

  @override
  void initState() {
    super.initState();
    _sales.load();
  }

  Future<void> _reload() => Future.wait([widget.desk.refresh(), _sales.load()]);

  Future<void> _dialog(String title, String message) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Đã hiểu'),
          ),
        ],
      ),
    );
  }

  Future<void> _write(
    Future<void> Function(RoomSalesApi api) action,
    String done,
  ) async {
    if (!_sales.canWrite) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _sales.write(action);
    } on ApiException catch (e) {
      if (!e.outcomeUnknown) {
        await _dialog('Chưa thực hiện được', e.message);
        return;
      }
      await _dialog(
        'Chưa biết đã lưu hay chưa',
        '${e.message}\nĐang tải lại để xem trạng thái thật trước khi bấm tiếp.',
      );
      if (mounted) await _sales.load();
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(done)));
  }

  /// Hết hôm nay: 0 giờ ngày hôm sau của ngày khách sạn.
  DateTime _endOfToday(DateTime today) =>
      DateTime.utc(today.year, today.month, today.day + 1);

  Future<void> _submit(SaleCapType type, int rooms) async {
    final caps = _sales.caps;
    if (caps == null) return;
    final from = _from ?? widget.desk.now;
    final to = _to ?? _endOfToday(caps.today);
    if (!to.isAfter(from)) {
      await _dialog('Chưa thực hiện được', 'Mốc cuối phải sau mốc đầu.');
      return;
    }
    await _write(
      (api) => api.setSaleCap(
        roomTypeId: type.roomTypeId,
        startsAt: from,
        endsAt: to,
        rooms: rooms,
      ),
      'Đã mở bán $rooms phòng ${type.name}',
    );
  }

  Future<DateTime?> _pickMoment(DateTime initial) async {
    final now = widget.desk.now;
    final first = DateTime.utc(now.year, now.month, now.day);
    final date = await showDatePicker(
      // Bản dịch có sẵn gợi ý mm/dd/yyyy trong khi ô gõ tay đọc ngày trước.
      fieldHintText: 'ngày/tháng/năm',
      context: context,
      initialDate: initial.isBefore(first) ? first : initial,
      firstDate: first,
      lastDate: DateTime.utc(now.year, now.month, now.day + 62),
      currentDate: now,
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (time == null) return null;
    return DateTime.utc(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
  }

  Widget _period(DateTime today) {
    final now = widget.desk.now;
    final from = _from;
    final to = _to;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          ActionChip(
            key: const ValueKey('saleFrom'),
            avatar: const Icon(Icons.schedule),
            label: Text(
              'Từ: ${from == null ? 'bây giờ' : formatMoment(from, now)}',
            ),
            onPressed: () async {
              final picked = await _pickMoment(from ?? now);
              if (picked != null && mounted) setState(() => _from = picked);
            },
          ),
          ActionChip(
            key: const ValueKey('saleTo'),
            avatar: const Icon(Icons.event),
            label: Text(
              'Đến: ${to == null ? 'hết hôm nay' : formatMoment(to, now)}',
            ),
            onPressed: () async {
              final picked = await _pickMoment(
                to ?? _endOfToday(today).subtract(const Duration(minutes: 1)),
              );
              if (picked != null && mounted) setState(() => _to = picked);
            },
          ),
          if (from != null || to != null)
            TextButton(
              onPressed: () => setState(() => _from = _to = null),
              child: const Text('Về mặc định'),
            ),
        ],
      ),
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _room(String roomId, String code, bool locked) {
    final key = ValueKey('lock-$roomId');
    final onPressed = _sales.canWrite
        ? () => _write(
            (api) => locked ? api.unlockRoom(roomId) : api.lockRoom(roomId),
            locked ? 'Đã mở khoá phòng $code' : 'Đã khoá phòng $code',
          )
        : null;
    if (!locked) {
      return OutlinedButton.icon(
        key: key,
        onPressed: onPressed,
        icon: const Icon(Icons.lock_open),
        label: Text(code),
      );
    }
    final colors = Theme.of(context).colorScheme;
    return FilledButton.icon(
      key: key,
      style: FilledButton.styleFrom(
        backgroundColor: colors.error,
        foregroundColor: colors.onError,
      ),
      onPressed: onPressed,
      icon: const Icon(Icons.lock),
      label: Text('$code · đang khoá'),
    );
  }

  List<Widget> _lockSection(List<RoomLock> locks) {
    final lockedIds = {for (final l in locks) l.roomId};
    // Phòng ngừng dùng chỉ hiện khi còn đang khoá, để mở được.
    final codes = {
      for (final r in widget.desk.rooms)
        if (r.active) r.id: r.code,
      for (final l in locks) l.roomId: l.roomCode,
    };
    final rooms = codes.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return [
      _heading('Khoá tạm phòng'),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: Text(
          'Chạm để khoá hoặc mở. Phòng khoá thì app Khách không bán tới khi mở lại.',
        ),
      ),
      for (final l in locks)
        ListTile(
          dense: true,
          leading: const Icon(Icons.lock),
          title: Text('Phòng ${l.roomCode} đang khoá'),
          subtitle: Text(
            [
              if (l.lockedAt case final at?)
                'Từ ${formatMoment(at, widget.desk.now)}',
              ?l.lockedByName,
            ].join(' · '),
          ),
        ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: rooms.isEmpty
            ? Text(
                widget.desk.loadedAt == null
                    ? 'Chưa tải được danh sách phòng.'
                    : 'Chưa có phòng nào.',
              )
            : Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in rooms)
                    _room(r.key, r.value, lockedIds.contains(r.key)),
                ],
              ),
      ),
    ];
  }

  Widget _body() {
    final locks = _sales.locks;
    final caps = _sales.caps;
    final error = _sales.error;
    if (locks == null || caps == null) {
      return Center(
        child: error == null
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 12,
                  children: [
                    Text(error, textAlign: TextAlign.center),
                    FilledButton(
                      onPressed: _reload,
                      child: const Text('Thử lại'),
                    ),
                  ],
                ),
              ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_sales.stale)
            ListTile(
              key: const ValueKey('staleSales'),
              leading: const Icon(Icons.warning_amber),
              title: const Text(
                'Dữ liệu dưới đây có thể chưa phải mới nhất. Chưa bấm được.',
              ),
              subtitle: error == null ? null : Text(error),
              trailing: TextButton(
                onPressed: _reload,
                child: const Text('Thử lại'),
              ),
            ),
          _heading('Số phòng mở bán trên app'),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(saleCapHint),
          ),
          _period(caps.today),
          if (caps.types.isEmpty)
            const ListTile(title: Text('Chưa có hạng phòng nào.')),
          for (final type in caps.types)
            _CapRow(
              key: ValueKey('cap-${type.roomTypeId}'),
              type: type,
              now: widget.desk.now,
              onSubmit: _sales.canWrite
                  ? (rooms) => _submit(type, rooms)
                  : null,
            ),
          const Divider(),
          ..._lockSection(locks),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _sales,
    // Đang gửi thì không cho đóng, để lỗi (nếu có) còn chỗ hiện.
    builder: (context, child) => PopScope(canPop: !_sales.busy, child: child!),
    child: _screen(context),
  );

  Widget _screen(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Bán trên app'),
      actions: [
        IconButton(
          key: const ValueKey('reloadSales'),
          tooltip: 'Tải lại',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListenableBuilder(
      listenable: Listenable.merge([_sales, widget.desk]),
      builder: (context, _) => Column(
        children: [
          if (_sales.busy) const LinearProgressIndicator(),
          Expanded(child: _body()),
        ],
      ),
    ),
  );
}

/// Một hạng: ô số điền sẵn lần nhập trước và nút xác nhận.
class _CapRow extends StatefulWidget {
  const _CapRow({
    super.key,
    required this.type,
    required this.now,
    required this.onSubmit,
  });

  final SaleCapType type;
  final DateTime now;

  /// `null` khi đang khoá thao tác.
  final void Function(int rooms)? onSubmit;

  @override
  State<_CapRow> createState() => _CapRowState();
}

class _CapRowState extends State<_CapRow> {
  late final _rooms = TextEditingController(text: _text(widget.type));
  String? _invalid;

  static String _text(SaleCapType type) => '${type.latest?.rooms ?? ''}';

  @override
  void didUpdateWidget(_CapRow old) {
    super.didUpdateWidget(old);
    // Máy khác vừa nhập số mới: theo số mới, trừ khi đang gõ dở số khác.
    if (_rooms.text == _text(old.type) &&
        _text(old.type) != _text(widget.type)) {
      _rooms.text = _text(widget.type);
    }
  }

  @override
  void dispose() {
    _rooms.dispose();
    super.dispose();
  }

  void _submit() {
    final rooms = int.tryParse(_rooms.text);
    final valid = rooms != null && rooms <= maxSaleCapRooms;
    setState(() => _invalid = valid ? null : 'Từ 0 đến $maxSaleCapRooms');
    if (valid) widget.onSubmit?.call(rooms);
  }

  @override
  Widget build(BuildContext context) {
    final type = widget.type;
    final latest = type.latest;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final input = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        SizedBox(
          width: 64 * scale,
          child: TextField(
            key: ValueKey('capRooms-${type.roomTypeId}'),
            controller: _rooms,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(errorText: _invalid, errorMaxLines: 3),
          ),
        ),
        FilledButton(
          key: ValueKey('capSubmit-${type.roomTypeId}'),
          onPressed: widget.onSubmit == null ? null : _submit,
          child: const Text('Xác nhận'),
        ),
      ],
    );
    // Cỡ chữ lớn: ô nhập xuống dưới, không ép tên hạng bẻ giữa chữ.
    final below = scale > 1.15;
    return ListTile(
      title: Text('${type.name} (${type.code})'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            type.enteredToday ? 'Hôm nay đã nhập' : 'Hôm nay chưa nhập',
            style: type.enteredToday
                ? null
                : TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          if (latest != null)
            Text(
              'Lần gần nhất: ${latest.rooms} phòng, '
              '${formatRange(latest.startsAt, latest.endsAt, widget.now)}',
            ),
          if (below) input,
        ],
      ),
      trailing: below ? null : input,
    );
  }
}
