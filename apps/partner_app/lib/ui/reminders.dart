import 'package:material_ui/material_ui.dart';

/// Cảnh báo luôn hiện, một dòng gọn. Chữ dài thì xuống dòng, không cắt.
class WarningRow extends StatelessWidget {
  const WarningRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    // Chữ to: nút đứng cạnh thì ép tiêu đề còn một cột hẹp, nên cho xuống dòng.
    final below =
        trailing != null && MediaQuery.textScalerOf(context).scale(10) > 13;
    final text = subtitle == null ? null : Text(subtitle!);
    return ListTile(
      dense: true,
      // Có nút bên cạnh thì giữ dòng cao 48 cho dễ chạm.
      visualDensity: trailing == null || below
          ? const VisualDensity(vertical: -4)
          : null,
      minVerticalPadding: 4,
      horizontalTitleGap: 8,
      leading: Icon(icon, size: 20),
      title: Text(title),
      subtitle: below
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [?text, trailing!],
            )
          : text,
      trailing: below ? null : trailing,
    );
  }
}

/// Một lời nhắc; [label] là tên ngắn ghi trên dòng gộp.
typedef Reminder = ({String label, Widget child});

/// Từ hai lời nhắc trở lên thì gộp vào một dòng "N lời nhắc", chạm để xem đủ.
/// Chỉ một thì hiện thẳng, trừ khi [compact].
class Reminders extends StatefulWidget {
  const Reminders({super.key, required this.items, this.compact = false});

  final List<Reminder> items;

  /// Khung thông báo đang chật: một lời nhắc cũng gộp, khỏi bị cắt nửa chừng.
  final bool compact;

  @override
  State<Reminders> createState() => _RemindersState();
}

class _RemindersState extends State<Reminders> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.length < (widget.compact ? 1 : 2)) {
      return Column(children: [for (final item in items) item.child]);
    }
    return Column(
      children: [
        ListTile(
          key: const ValueKey('reminders'),
          dense: true,
          // Khung chật thì dòng thấp hơn, khỏi bị cắt nửa chừng.
          visualDensity: widget.compact
              ? const VisualDensity(vertical: -2)
              : null,
          minVerticalPadding: 4,
          horizontalTitleGap: 8,
          tileColor: Theme.of(context).colorScheme.surfaceContainerHigh,
          leading: const Badge(
            child: Icon(Icons.notifications_outlined, size: 20),
          ),
          title: Text(
            '${items.length} lời nhắc: '
            '${items.map((item) => item.label).join(', ')}',
          ),
          trailing: Icon(_open ? Icons.expand_less : Icons.expand_more),
          onTap: () => setState(() => _open = !_open),
        ),
        if (_open)
          for (final item in items) item.child,
      ],
    );
  }
}
