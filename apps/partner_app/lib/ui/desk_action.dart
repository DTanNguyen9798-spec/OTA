import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';
import '../data/models.dart';

/// Chạy thao tác quầy, báo lỗi bằng hộp thoại (SnackBar sẽ nằm khuất sau).
/// Trả về `true` nếu làm được.
Future<bool> runDeskAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  // Nút vừa bấm có thể biến mất khi danh sách tải lại, nên giữ Navigator trước.
  final navigator = Navigator.of(context);
  try {
    await action();
    return true;
  } on FrontDeskException catch (error) {
    await showDeskError(navigator, error.message);
    return false;
  }
}

/// Hộp thoại "Chưa thực hiện được" của thao tác quầy.
Future<void> showDeskError(NavigatorState navigator, String message) async {
  if (!navigator.mounted) return;
  await showDialog<void>(
    context: navigator.context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Chưa thực hiện được'),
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

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Quay lại'),
        ),
        FilledButton(
          key: const ValueKey('confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Mã lỗi máy chủ trả khi đơn thuộc kỳ đối soát đã qua: hỏi lại rồi gửi kèm
/// `confirmEndedPeriod`.
const settlementPeriodEnded = 'settlement_period_ended';

/// Hỏi có vẫn đổi đơn thuộc kỳ đối soát đã qua không. [message] của máy chủ.
Future<bool> confirmEndedPeriod(BuildContext context, String message) =>
    confirmAction(
      context,
      title: 'Kỳ đối soát đã qua',
      body: '$message\nVẫn đổi thì có ghi nhật ký.',
      action: 'Vẫn đổi',
    );

/// "Đã dọn xong" (câu 101: A). Chỉ là lời nhắc nên không hỏi lại; quầy khác bấm trước thì vẫn
/// báo xong.
Future<void> markRoomCleaned(
  BuildContext context,
  FrontDeskStore store,
  Room room,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final ok = await runDeskAction(context, () => store.markCleaned(room));
  if (ok) {
    messenger?.showSnackBar(
      SnackBar(content: Text('Phòng ${room.code} đã dọn xong')),
    );
  }
}

/// Báo quầy dọn gấp sau khi trả phòng (câu 103: A): khách trả muộn, giờ dọn vướng khách kế
/// tiếp hoặc hạng đã kín, nên phòng bán lại được ngay. Phòng đã trả xong.
Future<void> showRushCleaning(
  NavigatorState navigator,
  String? roomCode,
) async {
  if (!navigator.mounted) return;
  final room = roomCode == null ? 'Phòng' : 'Phòng $roomCode';
  await showDialog<void>(
    context: navigator.context,
    builder: (context) => AlertDialog(
      scrollable: true,
      key: const ValueKey('rush-cleaning'),
      title: Text('$room cần dọn gấp'),
      content: const Text(
        'Đã trả phòng. Khách trả muộn nên không còn đủ phút dọn: phòng đã có '
        'khách kế tiếp hoặc hạng đã kín. Báo dọn ngay rồi bấm "Đã dọn xong".',
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Đã hiểu'),
        ),
      ],
    ),
  );
}
