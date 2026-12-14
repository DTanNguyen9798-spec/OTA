import 'package:customer_app/domain/nickname.dart';
import 'package:customer_app/widgets/nickname_length_formatter.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue _value(String text) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: text.length),
);

String _type(String before, String after) => const NicknameLengthFormatter()
    .formatEditUpdate(_value(before), _value(after))
    .text;

void main() {
  test('cho gõ đúng tới mức bộ kiểm chấp nhận', () {
    final full = '😀' * nicknameMaxLength;
    expect(_type('', full), full);
    expect(validateNickname(full), isNull);
    expect(_type(full, '$full😀'), full);
  });

  test('dán quá dài thì cắt, không xé đôi emoji ghép', () {
    const family = '👨‍👩‍👧'; // 5 code point
    expect(_type('', family * 5), family * 4);
    expect(_type('', 'ab${family * 4}'), 'ab${family * 3}');
  });

  test('cắt thì giữ vị trí con trỏ, kẹp trong phần còn lại', () {
    TextSelection cut(int offset) => const NicknameLengthFormatter()
        .formatEditUpdate(
          _value('abc'),
          TextEditingValue(
            text: 'a' * (nicknameMaxLength + 5),
            selection: TextSelection.collapsed(offset: offset),
          ),
        )
        .selection;

    expect(cut(3), const TextSelection.collapsed(offset: 3));
    expect(
      cut(nicknameMaxLength + 5),
      const TextSelection.collapsed(offset: nicknameMaxLength),
    );
  });
}
