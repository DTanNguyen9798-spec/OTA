import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/stay_guest_api.dart';
import 'package:partner_app/ui/stay_declaration_screen.dart';

import 'fake_api.dart';

class _Fake implements StayGuestApi {
  final gate = Completer<void>();

  @override
  Future<PendingDeclarations> pending({bool past = false}) async =>
      PendingDeclarations(
        stays: [
          PendingStay(
            bookingRoomId: 's1',
            bookingCode: 'MA-1',
            roomCode: '101',
            checkedInAt: DateTime.utc(2026, 12, 12, 12),
            checkedOutAt: null,
            guestCount: 1,
            guests: const [
              PendingGuest(
                id: 'g1',
                position: 1,
                missingFields: [],
                declarationStatus: 'not_declared',
              ),
            ],
          ),
        ],
        truncated: false,
      );

  @override
  Future<StayGuestSummary> declare(String id, {String? seen}) async {
    await gate.future;
    return StayGuestSummary(id: id, missingFields: const []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('đang đánh dấu đã khai thì chặn đóng màn', (tester) async {
    final api = _Fake();
    await tester.pumpWidget(
      MaterialApp(
        home: StayDeclarationScreen(
          api: api,
          canViewPast: false,
          canDelete: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(blocksPop(tester, StayDeclarationScreen), isFalse);
    await tester.tap(find.byKey(const ValueKey('declaration-declare-g1')));
    await tester.pump();
    expect(blocksPop(tester, StayDeclarationScreen), isTrue);
    api.gate.complete();
    await tester.pumpAndSettle();
    expect(blocksPop(tester, StayDeclarationScreen), isFalse);
  });
}
