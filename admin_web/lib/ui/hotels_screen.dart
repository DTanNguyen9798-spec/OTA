import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';
import 'areas_screen.dart' show formatCenter, parseCenter;

/// Khách sạn và toạ độ của từng khách sạn. App Khách hiện khoảng cách từ tâm
/// khu vực tới toạ độ này; thiếu một trong hai thì không hiện.
class HotelsScreen extends StatefulWidget {
  const HotelsScreen({super.key, required this.api});

  final AdminApi api;

  @override
  State<HotelsScreen> createState() => _HotelsScreenState();
}

class _HotelsScreenState extends State<HotelsScreen> {
  List<HotelLocation>? _hotels;
  bool _loading = false;

  /// Lần tải sau cùng: danh sách cũ về muộn không đè danh sách mới.
  int _loadSequence = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final sequence = ++_loadSequence;
    bool current() => mounted && sequence == _loadSequence;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final hotels = await widget.api.hotels();
      if (current()) setState(() => _hotels = hotels);
    } on ApiException catch (error) {
      if (current()) setState(() => _error = error.message);
    } catch (error, stack) {
      // Vd. phản hồi sai kiểu: vẫn báo lỗi ra màn hình.
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (current()) {
        setState(
          () => _error = 'Có lỗi không mong đợi.\nHãy tải lại danh sách.',
        );
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  Future<void> _edit(HotelLocation hotel) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => HotelLocationDialog(api: widget.api, hotel: hotel),
    );
    // null: bấm ra ngoài hoặc Esc, có thể sau một lần gửi không rõ kết quả.
    if (saved != false && mounted) await _load();
  }

  static String _subtitle(HotelLocation h) => [
    h.code,
    h.areaName ?? 'chưa gán khu vực',
    h.location == noAreaCenter ? 'chưa có toạ độ' : formatCenter(h.location),
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final hotels = _hotels;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Khách sạn', style: theme.textTheme.headlineSmall),
            ),
            IconButton(
              tooltip: 'Tải lại',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const Text(
          'App Khách hiện khoảng cách từ tâm khu vực tới khách sạn, nên cần cả '
          'toạ độ khách sạn ở đây và toạ độ tâm ở mục Khu vực.',
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              _error!,
              key: const ValueKey('hotelsError'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        const SizedBox(height: 12),
        if (hotels == null && _loading)
          const Center(child: CircularProgressIndicator())
        else if (hotels != null && hotels.isEmpty)
          const Text('Chưa có khách sạn nào.')
        else if (hotels != null)
          Card(
            child: Column(
              children: [
                for (final hotel in hotels)
                  ListTile(
                    key: ValueKey('hotel-${hotel.code}'),
                    title: Text(hotel.name),
                    subtitle: Text(_subtitle(hotel)),
                    trailing: IconButton(
                      key: ValueKey('editHotel-${hotel.code}'),
                      tooltip: 'Sửa toạ độ',
                      icon: const Icon(Icons.edit_location_alt_outlined),
                      onPressed: () => _edit(hotel),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Đặt hoặc xoá toạ độ của [hotel]. Trả `true` khi máy chủ đã ghi.
class HotelLocationDialog extends StatefulWidget {
  const HotelLocationDialog({
    super.key,
    required this.api,
    required this.hotel,
  });

  final AdminApi api;
  final HotelLocation hotel;

  @override
  State<HotelLocationDialog> createState() => _HotelLocationDialogState();
}

class _HotelLocationDialogState extends State<HotelLocationDialog> {
  late final _location = TextEditingController(
    text: formatCenter(widget.hotel.location),
  );
  bool _busy = false;
  String? _error;

  /// Đã có lần gửi không rõ kết quả: danh sách đang hiện có thể cũ, nên đóng hộp thoại
  /// là tải lại, và không dựa vào giá trị cũ để coi là "không đổi gì".
  bool _unknown = false;

  @override
  void dispose() {
    _location.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final location = parseCenter(_location.text);
    if (location == null) {
      return setState(
        () => _error = 'Toạ độ dạng "vĩ độ, kinh độ", vd. 10.7725, 106.6678.',
      );
    }
    if (!_unknown && location == widget.hotel.location) {
      return Navigator.pop(context, false);
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    String? failure;
    try {
      await widget.api.setHotelLocation(widget.hotel.code, location);
    } on ApiException catch (error) {
      _unknown = _unknown || error.outcomeUnknown;
      failure = error.outcomeUnknown
          ? '${error.message}\nBấm Lưu lần nữa cũng không sao.'
          : error.message;
    } catch (error, stack) {
      // Vd. phản hồi sai kiểu: vẫn báo lỗi ra, không để hộp thoại kẹt bận.
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      _unknown = true;
      failure = 'Có lỗi không mong đợi.\nBấm Lưu lần nữa cũng không sao.';
    }
    if (!mounted) return;
    if (failure == null) return Navigator.pop(context, true);
    setState(() {
      _busy = false;
      _error = failure;
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Đang gửi thì không đóng được, kể cả bấm ra ngoài: phải thấy kết quả.
    canPop: !_busy,
    child: AlertDialog(
      title: Text('Toạ độ ${widget.hotel.name}'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('hotelLocation'),
              controller: _location,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Toạ độ (vĩ độ, kinh độ)',
                helperText: 'Chép từ Google Maps. Để trống là xoá.',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const ValueKey('hotelLocationError'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, _unknown),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          key: const ValueKey('saveHotelLocation'),
          onPressed: _busy ? null : _save,
          child: const Text('Lưu'),
        ),
      ],
    ),
  );
}
