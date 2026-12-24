import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/app_scope.dart';

/// Nút mở [url] bằng ứng dụng khác. Mở không được thì hiện [failure] và nút chép [copyText].
class ExternalLinkButton extends StatefulWidget {
  const ExternalLinkButton({
    super.key,
    required this.url,
    required this.icon,
    required this.label,
    required this.failure,
    required this.copyText,
    required this.copyLabel,
  });

  final Uri url;
  final IconData icon;
  final String label;
  final String failure;
  final String copyText;
  final String copyLabel;

  @override
  State<ExternalLinkButton> createState() => _ExternalLinkButtonState();
}

class _ExternalLinkButtonState extends State<ExternalLinkButton> {
  bool _failed = false;

  Future<void> _open() async {
    final open = AppScope.of(context).openUrl;
    setState(() => _failed = false);
    var opened = false;
    try {
      opened = await open(widget.url);
    } catch (_) {
      // Máy không có ứng dụng nhận liên kết: báo như không mở được.
    }
    if (mounted && !opened) setState(() => _failed = true);
  }

  Future<void> _copy() async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: widget.copyText));
    messenger.showSnackBar(const SnackBar(content: Text('Đã chép.')));
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextButton.icon(
        onPressed: _open,
        icon: Icon(widget.icon, size: 18),
        label: Text(widget.label),
      ),
      if (_failed) ...[
        Text(
          widget.failure,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        TextButton.icon(
          onPressed: _copy,
          icon: const Icon(Icons.copy, size: 18),
          label: Text(widget.copyLabel),
        ),
      ],
    ],
  );
}
