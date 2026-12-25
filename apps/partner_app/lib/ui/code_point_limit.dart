import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Giới hạn theo điểm mã (`runes`) như máy chủ đếm. `maxLength` của [TextField]
/// đếm ký tự hiển thị: cờ, emoji ghép, dấu tổ hợp chiếm nhiều điểm mã nên lọt
/// qua app rồi bị máy chủ từ chối.
class CodePointLimit extends TextInputFormatter {
  const CodePointLimit(this.max);

  final int max;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.runes.length <= max) return newValue;
    // Chỉ cắt khi thêm vào cuối. Chèn hay thay ở giữa mà quá thì bỏ lần sửa,
    // không cắt mất đuôi đang có.
    if (oldValue.text.runes.length <= max &&
        !newValue.text.startsWith(oldValue.text)) {
      return oldValue;
    }
    if (oldValue.text.runes.length == max) return oldValue;
    // Cắt theo ký tự hiển thị để không xé đôi một emoji.
    final kept = StringBuffer();
    var length = 0;
    for (final character in newValue.text.characters) {
      length += character.runes.length;
      if (length > max) break;
      kept.write(character);
    }
    final text = kept.toString();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// Bộ đếm của ô dùng [CodePointLimit].
InputCounterWidgetBuilder codePointCounter(
  TextEditingController controller,
  int max,
) =>
    (context, {required currentLength, required isFocused, maxLength}) =>
        Text('${controller.text.runes.length}/$max');
