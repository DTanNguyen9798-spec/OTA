import 'package:material_ui/material_ui.dart';

/// Nhóm trong menu, theo thứ tự hiện.
enum ShellGroup {
  operations('Vận hành'),
  money('Tiền'),
  sales('Bán phòng'),
  manage('Quản lý');

  const ShellGroup(this.label);

  final String label;
}

/// Một mục của menu. Ai thấy mục nào do `HomeShell` quyết định; ở đây chỉ vẽ.
class ShellItem {
  const ShellItem(
    this.id,
    this.label,
    this.icon,
    this.onTap, {
    this.group,
    this.selected = false,
    this.badge,
  });

  /// Khoá của mục (`ValueKey`).
  final String id;
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  /// `null`: đứng riêng ngoài các nhóm (đăng xuất).
  final ShellGroup? group;
  final bool selected;

  /// Chấm nhắc trên biểu tượng: nghe [Listenable], hiện khi hàm trả `true`.
  final (Listenable, bool Function())? badge;
}

class ShellMenuTile extends StatelessWidget {
  const ShellMenuTile(this.item, {super.key});

  final ShellItem item;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(item.icon);
    return ListTile(
      key: ValueKey(item.id),
      minTileHeight: 48,
      selected: item.selected,
      selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
      selectedColor: Theme.of(context).colorScheme.onSecondaryContainer,
      leading: switch (item.badge) {
        (final listenable, final visible) => ListenableBuilder(
          listenable: listenable,
          builder: (context, _) =>
              Badge(isLabelVisible: visible(), child: icon),
        ),
        null => icon,
      },
      title: Text(item.label),
      onTap: item.onTap,
    );
  }
}

/// Các mục có nhóm thì xếp dưới tên nhóm; nhóm không có mục nào thì không hiện.
List<Widget> shellMenuGroups(BuildContext context, List<ShellItem> items) => [
  for (final group in ShellGroup.values)
    if (items.any((i) => i.group == group)) ...[
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Semantics(
          header: true,
          child: Text(
            group.label,
            style: Theme.of(context).textTheme.labelLarge!
                .copyWith(color: Theme.of(context).colorScheme.primary),
          ),
        ),
      ),
      for (final item in items)
        if (item.group == group) ShellMenuTile(item),
    ],
];

/// Nội dung thanh bên và ngăn kéo: các nhóm cuộn được, mục không nhóm ghim đáy.
class ShellMenu extends StatelessWidget {
  const ShellMenu({super.key, required this.items});

  final List<ShellItem> items;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: shellMenuGroups(context, items),
          ),
        ),
      ),
      const Divider(height: 1),
      for (final item in items)
        if (item.group == null) ShellMenuTile(item),
    ],
  );
}
