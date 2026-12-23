import 'package:material_ui/material_ui.dart';

/// Lời nhắn khi màn chặn đóng vì đang gửi: lý do thường gặp nhất.
const sendingBlockText = 'Đang gửi, chờ xong rồi bấm lại';

final _reasons = Expando<String>();

/// Màn chặn đóng (`PopScope`) vì lý do khác "đang gửi" thì ghi câu cần nhắc, gọi
/// trong `build`. `null` là trở về [sendingBlockText].
void setPopBlockReason(BuildContext context, String? reason) {
  final route = ModalRoute.of(context);
  if (route != null) _reasons[route] = reason;
}

/// Vì sao [route] đang chặn đóng, để nút "Xem đơn mới" báo cho lễ tân.
String popBlockReason(Route<Object?> route) =>
    _reasons[route] ?? sendingBlockText;
