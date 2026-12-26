import 'package:material_ui/material_ui.dart';

/// Từ bề rộng này trở lên dùng thanh bên, hẹp hơn dùng ngăn kéo.
const wideBreakpoint = 800.0;

/// Lề của một màn. [fab] chừa chỗ để nút nổi không che dòng cuối.
EdgeInsets pagePadding(BuildContext context, {bool fab = false}) {
  final side = MediaQuery.sizeOf(context).width < wideBreakpoint ? 16.0 : 24.0;
  return EdgeInsets.fromLTRB(side, side, side, fab ? 96 : side);
}

/// Hộp thoại không hiệu ứng khi người dùng bật giảm chuyển động.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) => showDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  animationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  builder: builder,
);

/// Hỏi lại trước thao tác khó hoàn tác.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  required Key actionKey,
}) async {
  final ok = await showAppDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Huỷ'),
        ),
        FilledButton(
          key: actionKey,
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok == true;
}

class PageHeader extends StatelessWidget {
  const PageHeader(this.title, {super.key, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(title, style: Theme.of(context).textTheme.headlineSmall),
      ),
      ?action,
    ],
  );
}

/// Lỗi trên một màn; [onRetry] chỉ dùng cho lỗi tải, không gửi lại lệnh ghi.
class ErrorNotice extends StatelessWidget {
  const ErrorNotice(this.message, {super.key, this.textKey, this.onRetry});

  final String message;
  final Key? textKey;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            message,
            key: textKey,
            style: TextStyle(color: scheme.onErrorContainer),
          ),
          if (onRetry != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: scheme.onErrorContainer,
                ),
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Thử lại'),
              ),
            ),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        children: [
          Icon(Icons.inbox_outlined, size: 40, color: scheme.outline),
          const SizedBox(height: 8),
          Text(message, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

const _accented = {
  'a': 'àáạảãâầấậẩẫăằắặẳẵ',
  'e': 'èéẹẻẽêềếệểễ',
  'i': 'ìíịỉĩ',
  'o': 'òóọỏõôồốộổỗơờớợởỡ',
  'u': 'ùúụủũưừứựửữ',
  'y': 'ỳýỵỷỹ',
  'd': 'đ',
};

final _plain = {
  for (final entry in _accented.entries)
    for (final rune in entry.value.runes) rune: entry.key.codeUnitAt(0),
};

/// Chữ thường, bỏ dấu (cả dấu tổ hợp): gõ "quan" tìm được "Quận".
String foldText(String text) => String.fromCharCodes([
  for (final rune in text.toLowerCase().runes)
    if (rune < 0x300 || rune > 0x36f) _plain[rune] ?? rune,
]);

/// Lọc dữ liệu đã tải ở máy, không gọi máy chủ.
List<T> filterRows<T>(
  List<T> rows,
  String query,
  List<String?> Function(T row) fields,
) {
  final needle = foldText(query.trim());
  if (needle.isEmpty) return rows;
  return [
    for (final row in rows)
      if (foldText(fields(row).nonNulls.join(' ')).contains(needle)) row,
  ];
}

class SearchField extends StatefulWidget {
  /// Khoá mặc định: dòng "đang tải lại", dòng lỗi phía trên hiện hay ẩn thì
  /// ListView vẫn giữ đúng ô này (không mất con trỏ).
  const SearchField({
    super.key = const ValueKey('searchRow'),
    required this.query,
    required this.onChanged,
    required this.label,
  });

  final String query;
  final ValueChanged<String> onChanged;
  final String label;

  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  late final _controller = TextEditingController(text: widget.query);

  @override
  void didUpdateWidget(SearchField old) {
    super.didUpdateWidget(old);
    if (widget.query != _controller.text) _controller.text = widget.query;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: TextField(
      key: const ValueKey('search'),
      controller: _controller,
      onChanged: widget.onChanged,
      // Khi bàn phím mở, chừa chỗ cho nút nổi "Thêm …" ở góc dưới.
      scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
      decoration: InputDecoration(
        labelText: widget.label,
        prefixIcon: const Icon(Icons.search),
        suffixIcon: widget.query.isEmpty
            ? null
            : IconButton(
                tooltip: 'Xoá ô tìm',
                icon: const Icon(Icons.clear),
                onPressed: () => widget.onChanged(''),
              ),
      ),
    ),
  );
}

/// Không dòng nào khớp ô tìm (khác với danh sách trống).
class NoMatch extends StatelessWidget {
  const NoMatch(this.query, {super.key});

  final String query;

  @override
  Widget build(BuildContext context) =>
      EmptyState('Không có dòng nào khớp "${query.trim()}".');
}

/// Đang tải lại, dữ liệu cũ vẫn ở dưới. Chữ tĩnh, không có hiệu ứng lặp.
class Reloading extends StatelessWidget {
  const Reloading({super.key, this.label = 'Đang tải lại…'});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(label, style: Theme.of(context).textTheme.bodySmall),
  );
}

/// Đang tải lần đầu. Bật giảm chuyển động thì chỉ hiện chữ, không quay.
class Loading extends StatelessWidget {
  const Loading({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: MediaQuery.disableAnimationsOf(context)
        ? const Text('Đang tải…')
        : const CircularProgressIndicator(),
  );
}
