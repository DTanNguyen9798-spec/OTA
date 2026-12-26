import 'package:material_ui/material_ui.dart';

import '../data/admin_api.dart';
import '../data/api_client.dart';
import 'areas_screen.dart' show formatCenter, parseCenter;
import 'common.dart';

/// Khách sạn, địa chỉ, toạ độ và số điện thoại. App Khách hiện khoảng cách từ tâm khu vực tới
/// toạ độ này (thiếu một trong hai thì không hiện), hiện địa chỉ, mở chỉ đường
/// và nút Gọi.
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
  String _query = '';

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
    final saved = await showAppDialog<bool>(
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
    ?h.address,
    ?h.phone,
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final hotels = _hotels;
    final shown = filterRows(
      hotels ?? const <HotelLocation>[],
      _query,
      (h) => [h.name, _subtitle(h)],
    );
    return ListView(
      padding: pagePadding(context),
      children: [
        PageHeader(
          'Khách sạn',
          action: IconButton(
            tooltip: 'Tải lại',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ),
        const Text(
          'App Khách hiện khoảng cách từ tâm khu vực tới khách sạn, nên cần cả '
          'toạ độ khách sạn ở đây và toạ độ tâm ở mục Khu vực. Khách thấy địa '
          'chỉ và bấm Chỉ đường theo toạ độ, chưa có toạ độ thì theo địa chỉ. '
          'Có số điện thoại thì khách thấy nút Gọi.',
        ),
        if (_loading && hotels != null) const Reloading(),
        if (_error != null)
          ErrorNotice(
            _error!,
            textKey: const ValueKey('hotelsError'),
            onRetry: _load,
          ),
        if (hotels != null && hotels.isNotEmpty)
          SearchField(
            query: _query,
            label: 'Tìm khách sạn (tên, mã, khu vực)',
            onChanged: (value) => setState(() => _query = value),
          ),
        const SizedBox(height: 4),
        if (hotels == null && _loading)
          const Loading()
        else if (hotels != null && hotels.isEmpty)
          const EmptyState('Chưa có khách sạn nào.')
        else if (hotels != null && shown.isEmpty)
          NoMatch(_query)
        else
          // Mỗi khách sạn một thẻ để danh sách chỉ dựng dòng đang thấy.
          for (final hotel in shown)
            Card(
              key: ValueKey('hotelCard-${hotel.code}'),
              // Cắt hiệu ứng nhấn theo góc bo của thẻ.
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                key: ValueKey('hotel-${hotel.code}'),
                title: Text(hotel.name),
                subtitle: Text(_subtitle(hotel)),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  semanticLabel: 'Sửa địa chỉ, toạ độ, số điện thoại',
                ),
                onTap: () => _edit(hotel),
              ),
            ),
      ],
    );
  }
}

/// Đặt hoặc xoá địa chỉ, toạ độ, số điện thoại của [hotel]. Trả `true` khi máy chủ đã ghi.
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
  late final _address = TextEditingController(text: widget.hotel.address ?? '');
  late final _phone = TextEditingController(text: widget.hotel.phone ?? '');
  bool _busy = false;
  String? _error;

  /// Đã có lần gửi không rõ kết quả: danh sách đang hiện có thể cũ, nên đóng hộp thoại
  /// là tải lại, và không dựa vào giá trị cũ để coi là "không đổi gì".
  bool _unknown = false;

  /// Phần đã từng gửi: chỉ phần này mới gửi lại, để không đè phần người khác vừa sửa.
  bool _sentLocation = false;
  bool _sentAddress = false;
  bool _sentPhone = false;

  @override
  void dispose() {
    _location.dispose();
    _address.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final location = parseCenter(_location.text);
    if (location == null) {
      return setState(
        () => _error = 'Toạ độ dạng "vĩ độ, kinh độ", vd. 10.7725, 106.6678.',
      );
    }
    final address = _address.text.trim();
    final addressChanged = address != (widget.hotel.address ?? '');
    final phone = _phone.text.trim();
    final phoneChanged = phone != (widget.hotel.phone ?? '');
    final moved = location != widget.hotel.location;
    if (!_unknown && !addressChanged && !phoneChanged && !moved) {
      return Navigator.pop(context, false);
    }
    // Không đổi thì không gửi, để không đè phần người khác vừa sửa.
    final sentBefore = (_sentLocation, _sentAddress, _sentPhone);
    _sentLocation = _sentLocation || moved;
    _sentAddress = _sentAddress || addressChanged;
    _sentPhone = _sentPhone || phoneChanged;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? failure;
    try {
      await widget.api.setHotelLocation(
        widget.hotel.code,
        _sentLocation ? location : null,
        address: _sentAddress ? address : null,
        phone: _sentPhone ? phone : null,
      );
    } on ApiException catch (error) {
      // Máy chủ từ chối rõ là chưa ghi gì: chỉ giữ cờ của các lần không rõ trước.
      if (!error.outcomeUnknown) {
        _sentLocation = sentBefore.$1;
        _sentAddress = sentBefore.$2;
        _sentPhone = sentBefore.$3;
      }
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
    // Né lỗi dart2js (Dart 3.14.2, chỉ bản release): biến cục bộ gán trong try/catch mà
    // bị closure bắt thì lần đọc sau đó có thể ra biến tạm khác, `== null` sai. Chép
    // sang `final` ngay sau try/catch rồi chỉ dùng bản chép.
    final message = failure;
    if (!mounted) return;
    if (message == null) return Navigator.pop(context, true);
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Đang gửi thì không đóng được, kể cả bấm ra ngoài: phải thấy kết quả.
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      title: Text('Thông tin ${widget.hotel.name}'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('hotelAddress'),
              controller: _address,
              enabled: !_busy,
              maxLength: hotelAddressMax,
              decoration: const InputDecoration(
                labelText: 'Địa chỉ',
                helperText: 'Số nhà, đường, phường, quận. Để trống là xoá.',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('hotelLocation'),
              controller: _location,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Toạ độ',
                helperText:
                    'Vĩ độ, kinh độ, chép từ Google Maps. Để trống là xoá.',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('hotelPhone'),
              controller: _phone,
              enabled: !_busy,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Số điện thoại',
                helperText: 'Khách nào cũng thấy số này. Để trống là xoá.',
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
