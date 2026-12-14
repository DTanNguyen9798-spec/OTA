import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../domain/nickname.dart';

/// Giới hạn ô biệt danh theo cách đếm của bộ kiểm (code point).
///
/// `maxLength` của TextField đếm theo cụm ký tự nhìn thấy nên không dùng được.
/// Khi cắt bớt thì cắt theo cả cụm, không xé đôi emoji ghép.
class NicknameLengthFormatter extends TextInputFormatter {
  const NicknameLengthFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.runes.length <= nicknameMaxLength) return newValue;
    // Đã đầy mà gõ thêm: giữ nguyên, không làm mất chữ ở cuối.
    if (oldValue.text.runes.length == nicknameMaxLength &&
        oldValue.selection.isCollapsed) {
      return oldValue;
    }
    final kept = StringBuffer();
    var count = 0;
    for (final cluster in newValue.text.characters) {
      count += cluster.runes.length;
      if (count > nicknameMaxLength) break;
      kept.write(cluster);
    }
    final text = kept.toString();
    return TextEditingValue(
      text: text,
      // Giữ con trỏ/vùng chọn đang có, chỉ kéo về trong phần còn lại.
      selection: newValue.selection.copyWith(
        baseOffset: min(newValue.selection.baseOffset, text.length),
        extentOffset: min(newValue.selection.extentOffset, text.length),
      ),
    );
  }
}
