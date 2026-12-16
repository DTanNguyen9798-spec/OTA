import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';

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
