import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/ui/theme.dart';

void main() {
  testWidgets('dòng gợi ý dài trong hộp thoại hẹp xuống dòng, không cắt', (
    tester,
  ) async {
    const help = 'Để đăng nhập. 2-16 chữ hoặc số, bắt đầu bằng chữ';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: TextField(
                maxLength: 16,
                decoration: InputDecoration(helperText: help),
              ),
            ),
          ),
        ),
      ),
    );
    final text = tester.renderObject<RenderParagraph>(find.text(help));
    expect(text.didExceedMaxLines, isFalse);
  });
}
