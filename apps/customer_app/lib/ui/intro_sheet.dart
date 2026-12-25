import 'package:material_ui/material_ui.dart';

import '../data/api/device_key.dart';
import '../domain/stay_window.dart';
import 'motion.dart';
import 'stay_picker_sheet.dart';
import 'widgets.dart';

/// Cờ "đã xem giới thiệu" trên máy. Không chứa gì về khách.
const introSeenKey = 'intro_seen';

/// Hiện tấm giới thiệu nếu máy này chưa xem. Kho lỗi hoặc treo thì bỏ qua: lời giới
/// thiệu không được cản khách tìm phòng.
Future<void> showIntroOnce(BuildContext context, SecretStore store) async {
  try {
    const limit = Duration(seconds: 2);
    if (await store.read(introSeenKey).timeout(limit) != null) return;
    if (!context.mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    // Ghi trước khi hiện: đóng app giữa chừng cũng không hiện lại.
    await store.write(introSeenKey, '1').timeout(limit);
  } on Object {
    return;
  }
  // Khách có thể đã mở màn khác trong lúc ghi: không chen ngang việc đặt phòng.
  if (!context.mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    sheetAnimationStyle: sheetAnimation(context),
    builder: (context) => const _IntroSheet(),
  );
}

class _IntroSheet extends StatelessWidget {
  const _IntroSheet();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final benefits = [
      (Icons.person_off_outlined, 'Không cần tài khoản, đặt bằng biệt danh.'),
      (
        Icons.timer_outlined,
        'Phòng được giữ ${holdDuration.inMinutes} phút để bạn xác nhận.',
      ),
      (Icons.payments_outlined, 'App chưa thu tiền khi bạn đặt phòng.'),
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.xl, 0, Space.xl, Space.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Đặt phòng theo giờ', style: t.textTheme.titleLarge),
            const SizedBox(height: Space.m),
            for (final (icon, text) in benefits)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.m),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: c.primary),
                    const SizedBox(width: Space.m),
                    Expanded(child: Text(text)),
                  ],
                ),
              ),
            const SizedBox(height: Space.s),
            FilledButton(
              onPressed: () => popOnce<void>(context, null),
              child: const Text('Bắt đầu'),
            ),
            TextButton(
              onPressed: () => popOnce<void>(context, null),
              child: const Text('Để sau'),
            ),
          ],
        ),
      ),
    );
  }
}
