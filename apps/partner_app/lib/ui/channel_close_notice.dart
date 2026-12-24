import 'package:material_ui/material_ui.dart';

import '../data/channel_closing_api.dart';
import 'format.dart';

const _manualClose =
    'App không tự đóng kênh: quầy đóng trên trang của từng kênh.';

/// "Phòng Deluxe còn 1: đóng trên G2J, ezCloud (từ 19:30)".
String describeCloseAlert(ChannelCloseAlert a, DateTime now) {
  final name = a.roomTypeName.toLowerCase().startsWith('phòng ')
      ? a.roomTypeName
      : 'Phòng ${a.roomTypeName}';
  return '$name còn ${a.roomsLeft}: đóng trên ${a.channelNames.join(', ')} '
      '(${a.firstAt.isAfter(now) ? 'từ ${formatMoment(a.firstAt, now)}' : 'ngay bây giờ'})';
}

/// Lời nhắc đóng kênh trên màn chính: hiện dòng đầu, bấm xem đủ. Không kêu chuông.
class ChannelCloseNotice extends StatelessWidget {
  const ChannelCloseNotice({
    super.key,
    required this.alerts,
    required this.now,
  });

  /// Không rỗng.
  final List<ChannelCloseAlert> alerts;
  final DateTime now;

  void _showAll(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Cần đóng kênh'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            const Text(_manualClose),
            for (final a in alerts) Text(describeCloseAlert(a, now)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Đóng'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final more = alerts.length - 1;
    return ListTile(
      key: const ValueKey('channelCloseAlerts'),
      dense: true,
      leading: const Badge(child: Icon(Icons.event_busy_outlined)),
      title: Text(describeCloseAlert(alerts.first, now)),
      subtitle: Text(
        more > 0 ? 'Còn $more hạng phòng khác. $_manualClose' : _manualClose,
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _showAll(context),
    );
  }
}
