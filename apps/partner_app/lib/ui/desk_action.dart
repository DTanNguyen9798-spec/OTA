import 'package:material_ui/material_ui.dart';

import '../data/front_desk_store.dart';

/// Chạy thao tác quầy, báo lỗi bằng hộp thoại (SnackBar sẽ nằm khuất sau).
/// Trả về `true` nếu làm được.
bool runDeskAction(BuildContext context, VoidCallback action) {
  try {
    action();
    return true;
  } on FrontDeskException catch (error) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Chưa thực hiện được'),
        content: Text(error.message),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Đã hiểu'),
          ),
        ],
      ),
    );
    return false;
  }
}
