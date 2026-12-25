import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_store.dart';
import 'package:partner_app/data/payment_reviews_api.dart';
import 'package:partner_app/data/session.dart';
import 'package:partner_app/ui/home_shell.dart';
import 'package:partner_app/ui/payment_review_screen.dart';
import 'package:partner_app/ui/pop_block.dart';

import 'fake_api.dart';

class _SlowReviews extends _FakeReviews {
  _SlowReviews(super.items);

  final gate = Completer<void>();

  @override
  Future<Object?> approve({
    required String requestId,
    required List<ReviewDecision> items,
  }) async {
    await gate.future;
    return super.approve(requestId: requestId, items: items);
  }
}

ReviewQueueItem _item(
  String id, {
  int expected = 500000,
  int? amount,
  String status = 'pending',
  DateTime? reviewedAt,
}) => ReviewQueueItem(
  paymentId: id,
  bookingId: 'b-$id',
  bookingCode: 'MA-$id',
  channelCode: 'g2j',
  externalCode: 'G-$id',
  kind: 'booking',
  status: status,
  amountVnd: amount ?? expected,
  expectedVnd: expected,
  recordedAt: DateTime.utc(2026, 12, 16, 9),
  outcome: null,
  receivedVnd: null,
  reviewedAt: reviewedAt,
);

class _FakeReviews implements PaymentReviewsApi {
  _FakeReviews(this.items);

  List<ReviewQueueItem> items;
  bool truncated = false;
  final queries = <String?>[];
  final requestIds = <String>[];
  final sent = <List<String>>[];
  ApiException? failApprove;
  ApiException? failQueue;

  @override
  Future<ReviewQueue> queue({String? status}) async {
    queries.add(status);
    if (failQueue case final e?) throw e;
    return (items: items, truncated: truncated);
  }

  @override
  Future<Object?> approve({
    required String requestId,
    required List<ReviewDecision> items,
  }) async {
    requestIds.add(requestId);
    sent.add([
      for (final i in items) '${i.paymentId} ${i.receivedVnd} ${i.outcome}',
    ]);
    // Máy chủ ghi xong rồi mới mất phản hồi: khoản rời hàng chờ.
    final done = {for (final i in items) i.paymentId};
    this.items = [
      for (final i in this.items)
        if (!done.contains(i.paymentId)) i,
    ];
    if (failApprove case final e?) throw e;
    return {'requestId': requestId, 'items': []};
  }
}

/// Máy chủ giữ khoản trên danh sách sau khi duyệt (lọc Đã duyệt).
class _KeepReviews extends _FakeReviews {
  _KeepReviews(super.items);

  @override
  Future<Object?> approve({
    required String requestId,
    required List<ReviewDecision> items,
  }) async {
    final before = this.items;
    try {
      return await super.approve(requestId: requestId, items: items);
    } finally {
      this.items = before;
    }
  }
}

/// Người khác vừa duyệt: máy chủ từ chối cả lượt, danh sách đã đổi thành [after].
class _ChangedReviews extends _FakeReviews {
  _ChangedReviews(super.items, this.after);

  final List<ReviewQueueItem> after;

  @override
  Future<Object?> approve({
    required String requestId,
    required List<ReviewDecision> items,
  }) async {
    this.items = after;
    throw const ApiException(
      'Có khoản vừa được duyệt từ nơi khác.',
      statusCode: 409,
      errorCode: 'review_changed',
    );
  }
}

Future<void> _pump(WidgetTester tester, _FakeReviews api) async {
  tester.view
    ..physicalSize = const Size(800, 2400)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: PaymentReviewScreen(api: api)));
  await tester.pumpAndSettle();
}

Future<void> _received(WidgetTester tester, String id, String text) async {
  await tester.enterText(find.byKey(ValueKey('received-$id')), text);
  await tester.pump();
}

Future<void> _select(WidgetTester tester, String id) async {
  await tester.tap(find.byKey(ValueKey('select-$id')));
  await tester.pump();
}

Future<void> _approveAndConfirm(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('approve')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('confirm')));
  await tester.pumpAndSettle();
}

String _outcome(WidgetTester tester, String id) =>
    tester.widget<Text>(find.byKey(ValueKey('outcome-$id'))).data!;

void main() {
  testWidgets('đang gửi hoặc còn lượt treo thì chặn đóng màn', (tester) async {
    final api = _SlowReviews([_item('1')]);
    await _pump(tester, api);
    await _received(tester, '1', '500000');
    await _select(tester, '1');
    expect(blocksPop(tester, PaymentReviewScreen), isFalse);
    await tester.tap(find.byKey(const ValueKey('approve')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(blocksPop(tester, PaymentReviewScreen), isTrue);
    final route = ModalRoute.of(
      tester.element(find.byType(PaymentReviewScreen)),
    )!;
    expect(popBlockReason(route), sendingBlockText);

    api.failApprove = const ApiException('Mất mạng');
    api.gate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('resend-pending')), findsOneWidget);
    expect(blocksPop(tester, PaymentReviewScreen), isTrue);
    expect(popBlockReason(route), contains('gửi lại hoặc bỏ lượt'));

    // Nút quay lại: hỏi trước khi rời.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Rời màn duyệt?'), findsOneWidget);
    await tester.tap(find.text('Quay lại'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('drop-pending')));
    await tester.pump();
    expect(blocksPop(tester, PaymentReviewScreen), isFalse);
  });

  group('quyền duyệt chuyển khoản', () {
    Staff staff(String role, [List<String> permissions = const []]) => Staff(
      displayName: 'A',
      mustChangePassword: false,
      role: role,
      permissions: permissions,
    );

    test('Chủ luôn có; người khác chỉ khi được cấp', () {
      expect(staff('owner').canApprovePayments, isTrue);
      for (final r in ['manager', 'receptionist', 'accountant']) {
        expect(staff(r).canApprovePayments, isFalse);
        expect(
          staff(r, ['approve_channel_bookings']).canApprovePayments,
          isFalse,
        );
        expect(staff(r, ['approve_payments']).canApprovePayments, isTrue);
      }
    });

    test('đọc permissions từ auth/me; đăng nhập không có thì rỗng', () {
      final me = Staff.fromJson({
        'displayName': 'A',
        'mustChangePassword': false,
        'role': 'accountant',
        'permissions': ['approve_payments'],
      });
      expect(me.canApprovePayments, isTrue);
      final login = Staff.fromJson({
        'displayName': 'A',
        'mustChangePassword': false,
        'role': 'accountant',
      });
      expect(login.permissions, isEmpty);
    });
  });

  group('HttpPaymentReviewsApi', () {
    test('GET hàng chờ, lọc trạng thái; POST đủ trường', () async {
      final requests = <http.Request>[];
      final api = HttpPaymentReviewsApi(
        ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient((request) async {
            requests.add(request);
            final body = request.method == 'GET'
                ? [
                    {
                      'paymentId': 'p1',
                      'bookingId': 'b1',
                      'bookingCode': 'MA1',
                      'channelCode': 'g2j',
                      'externalCode': null,
                      'kind': 'booking',
                      'status': 're_review',
                      'amountVnd': 500000,
                      'expectedVnd': 400000,
                      'recordedAt': '2026-12-16T02:00:00.000Z',
                      'outcome': 'matched',
                      'receivedVnd': 500000,
                      'reviewedAt': '2026-12-16T03:00:00.123Z',
                    },
                  ]
                : {'requestId': 'x', 'items': []};
            return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
          }),
        ),
      );
      final (:items, :truncated) = await api.queue(status: 'reviewed');
      expect(truncated, isFalse);
      expect(requests.single.url.path, '/payment-reviews');
      expect(requests.single.url.queryParameters, {'status': 'reviewed'});
      expect(items.single.expectedVnd, 400000);
      expect(items.single.outcome, 'matched');

      await api.queue();
      expect(requests.last.url.queryParameters, isEmpty);

      await api.approve(
        requestId: 'rid',
        items: [
          ReviewDecision(
            paymentId: 'p1',
            receivedVnd: 0,
            outcome: 'cancelled',
            expectedReviewedAt: items.single.reviewedAt,
            expectedVnd: items.single.expectedVnd,
          ),
          const ReviewDecision(
            paymentId: 'p2',
            receivedVnd: 0,
            outcome: 'cancelled',
            expectedReviewedAt: null,
            expectedVnd: 1,
          ),
        ],
      );
      expect(jsonDecode(requests.last.body), {
        'requestId': 'rid',
        'items': [
          {
            'paymentId': 'p1',
            'receivedVnd': 0,
            'outcome': 'cancelled',
            'expectedReviewedAt': '2026-12-16T03:00:00.123Z',
            'expectedVnd': 400000,
          },
          {
            'paymentId': 'p2',
            'receivedVnd': 0,
            'outcome': 'cancelled',
            'expectedReviewedAt': null,
            'expectedVnd': 1,
          },
        ],
      });
    });

    test('header X-Truncated: true thì báo danh sách bị cắt', () async {
      final api = HttpPaymentReviewsApi(
        ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient(
            (_) async =>
                http.Response('[]', 200, headers: {'x-truncated': 'true'}),
          ),
        ),
      );
      expect((await api.queue()).truncated, isTrue);
    });

    test('phản hồi sai dạng thành ApiException', () async {
      final api = HttpPaymentReviewsApi(
        ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode([
                {'paymentId': 'p1', 'status': 'la'},
              ]),
              200,
            ),
          ),
        ),
      );
      await expectLater(api.queue(), throwsA(isA<ApiException>()));
    });
  });

  testWidgets('kết quả suy từ thực nhận; số nhập theo quy tắc khoản thu', (
    tester,
  ) async {
    await _pump(tester, _FakeReviews([_item('p1')]));
    await _received(tester, 'p1', '500.000');
    expect(_outcome(tester, 'p1'), 'Kết quả: Đã khớp');
    await _received(tester, 'p1', '450 000');
    expect(_outcome(tester, 'p1'), 'Kết quả: Lệch tiền');
    await _received(tester, 'p1', '0');
    expect(_outcome(tester, 'p1'), 'Kết quả: Chưa thấy tiền');
    await tester.tap(find.byKey(const ValueKey('cancelled-p1')));
    await tester.pump();
    expect(_outcome(tester, 'p1'), 'Kết quả: Không nhận tiền – Đã hủy booking');
    await _received(tester, 'p1', '1,5');
    expect(find.byKey(const ValueKey('outcome-p1')), findsNothing);
    expect(
      find.text('Thực nhận phải là số nguyên từ 0 đến 1000000000'),
      findsOneWidget,
    );
  });

  testWidgets('duyệt hàng loạt: gửi một lượt, chỉ khoản đã chọn', (
    tester,
  ) async {
    final api = _FakeReviews([
      _item('p1'),
      _item('p2', expected: 300000),
      _item('p3'),
    ]);
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('full-p1')));
    await _received(tester, 'p2', '200000');
    await _select(tester, 'p2');
    await _received(tester, 'p3', '500000');
    expect(find.text('Duyệt 2 khoản'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('approve')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Phải nhận: 800.000 đ'), findsOneWidget);
    expect(find.textContaining('Thực nhận: 700.000 đ'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm')));
    await tester.pumpAndSettle();

    expect(api.sent, [
      ['p1 500000 matched', 'p2 200000 mismatched'],
    ]);
    expect(find.text('Đã duyệt 2 khoản.'), findsOneWidget);
    expect(find.byKey(const ValueKey('review-p1')), findsNothing);
    expect(find.byKey(const ValueKey('review-p3')), findsOneWidget);
  });

  testWidgets('khoản đã chọn mà chưa nhập thực nhận thì không gửi', (
    tester,
  ) async {
    final api = _FakeReviews([_item('p1')]);
    await _pump(tester, api);
    await _select(tester, 'p1');
    await tester.tap(find.byKey(const ValueKey('approve')));
    await tester.pumpAndSettle();
    expect(find.text('Khoản MA-p1: Chưa nhập thực nhận'), findsOneWidget);
    expect(api.requestIds, isEmpty);
  });

  testWidgets('lượt treo: tải lại, khoá duyệt mới, gửi lại cùng requestId', (
    tester,
  ) async {
    final api = _FakeReviews([_item('p1'), _item('p2')])
      ..failApprove = const ApiException('Mất mạng.');
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('full-p1')));
    await tester.tap(find.byKey(const ValueKey('full-p2')));
    await tester.pump();
    await _approveAndConfirm(tester);

    expect(find.textContaining('Hàng chờ đã được tải lại'), findsOneWidget);
    // Máy chủ đã ghi: hàng chờ tải lại không còn hai khoản đó.
    expect(api.queries, hasLength(2));
    expect(find.byKey(const ValueKey('review-p1')), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('approve')))
          .onPressed,
      isNull,
    );

    api.failApprove = null;
    await tester.tap(find.byKey(const ValueKey('resend-pending')));
    await tester.pumpAndSettle();
    expect(api.requestIds, hasLength(2));
    expect(api.requestIds[0], api.requestIds[1]);
    expect(api.sent[0], api.sent[1]);
    expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
    expect(find.text('Đã duyệt 2 khoản.'), findsOneWidget);
  });

  testWidgets('bỏ lượt treo rồi duyệt lại thì dùng mã mới', (tester) async {
    final api = _FakeReviews([_item('p1')])
      ..failApprove = const ApiException('Mất mạng.');
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('full-p1')));
    await tester.pump();
    await _approveAndConfirm(tester);
    // Máy chủ chưa ghi: khoản vẫn trong hàng chờ.
    api.items = [_item('p1')];
    await tester.tap(find.byKey(const ValueKey('reload')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drop-pending')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('full-p1')));
    await tester.pump();

    api.failApprove = null;
    await _approveAndConfirm(tester);
    expect(api.requestIds, hasLength(2));
    expect(api.requestIds[0], isNot(api.requestIds[1]));
  });

  testWidgets('không tải lại được: báo rõ và khoá cả gửi lại', (tester) async {
    final api = _FakeReviews([_item('p1')])
      ..failApprove = const ApiException('Mất mạng.');
    await _pump(tester, api);
    api.failQueue = const ApiException('Mất mạng.');
    await tester.tap(find.byKey(const ValueKey('full-p1')));
    await tester.pump();
    await _approveAndConfirm(tester);

    expect(find.textContaining('CHƯA tải lại được'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('resend-pending')))
          .onPressed,
      isNull,
    );
    expect(find.byKey(const ValueKey('reload-stale')), findsOneWidget);
  });

  group('gửi lại lượt treo', () {
    Future<_FakeReviews> pending(
      WidgetTester tester, [
      ApiException error = const ApiException('Mất mạng.'),
    ]) async {
      final api = _KeepReviews([_item('p1')])..failApprove = error;
      await _pump(tester, api);
      await tester.tap(find.byKey(const ValueKey('full-p1')));
      await tester.pump();
      await _approveAndConfirm(tester);
      return api;
    }

    Future<void> resend(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('resend-pending')));
      await tester.pumpAndSettle();
    }

    VoidCallback? approve(WidgetTester tester) => tester
        .widget<FilledButton>(find.byKey(const ValueKey('approve')))
        .onPressed;

    for (final status in [429, 500, 503]) {
      testWidgets('nhận $status: giữ lượt, cùng mã', (tester) async {
        final api = await pending(tester);
        api.failApprove = ApiException('Máy chủ bận', statusCode: status);
        await resend(tester);
        expect(find.textContaining('Máy chủ bận'), findsOneWidget);
        expect(find.textContaining('Vẫn chưa rõ'), findsOneWidget);
        expect(approve(tester), isNull);
        expect(blocksPop(tester, PaymentReviewScreen), isTrue);
        api.failApprove = null;
        await resend(tester);
        expect(api.requestIds, hasLength(3));
        expect(api.requestIds.toSet(), hasLength(1));
        expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
        expect(blocksPop(tester, PaymentReviewScreen), isFalse);
      });
    }

    for (final status in [500, 502, 503, 504]) {
      testWidgets('lần đầu nhận $status: giữ lượt, gửi lại cùng mã', (
        tester,
      ) async {
        final api = await pending(
          tester,
          ApiException('Máy chủ đang lỗi', statusCode: status),
        );
        expect(
          find.textContaining('Chưa rõ máy chủ đã ghi lượt duyệt hay chưa'),
          findsOneWidget,
        );
        expect(approve(tester), isNull);
        expect(blocksPop(tester, PaymentReviewScreen), isTrue);
        api.failApprove = null;
        await resend(tester);
        expect(api.requestIds, hasLength(2));
        expect(api.requestIds.toSet(), hasLength(1));
        expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
      });
    }

    testWidgets('lần đầu nhận 503 có mã lỗi: chắc chắn chưa ghi, bỏ lượt', (
      tester,
    ) async {
      await pending(
        tester,
        const ApiException('Tạm ngưng', statusCode: 503, errorCode: 'ma_loi'),
      );
      expect(find.text('Tạm ngưng'), findsOneWidget);
      expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
      expect(approve(tester), isNotNull);
    });

    testWidgets('bị từ chối: tải lại được mới bỏ lượt', (tester) async {
      final api = await pending(tester);
      api
        ..failApprove = const ApiException('Bị từ chối', statusCode: 403)
        ..failQueue = const ApiException('Mất mạng.');
      await resend(tester);
      expect(find.textContaining('CHƯA tải lại được'), findsOneWidget);
      expect(find.byKey(const ValueKey('resend-pending')), findsOneWidget);
      api.failQueue = null;
      await tester.tap(find.byKey(const ValueKey('reload-stale')));
      await tester.pumpAndSettle();
      await resend(tester);
      expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
      expect(
        find.textContaining('Lần gửi trước có thể đã ghi'),
        findsOneWidget,
      );
      expect(approve(tester), isNotNull);
    });
  });

  testWidgets('lỗi rõ kết quả (403) không giữ lượt treo', (tester) async {
    final api = _FakeReviews([_item('p1')])
      ..failApprove = const ApiException(
        'Không có quyền duyệt chuyển khoản',
        statusCode: 403,
      );
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('full-p1')));
    await tester.pump();
    await _approveAndConfirm(tester);
    expect(find.text('Không có quyền duyệt chuyển khoản'), findsOneWidget);
    expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
  });

  testWidgets('lọc Đã duyệt gọi máy chủ với status=reviewed', (tester) async {
    final api = _FakeReviews([_item('p1')]);
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('filter-reviewed')));
    await tester.pumpAndSettle();
    expect(api.queries, [null, 'reviewed']);
  });

  testWidgets('hộp xác nhận liệt kê mã khoản đã chọn', (tester) async {
    final api = _FakeReviews([_item('p1'), _item('p2'), _item('p3')]);
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('full-p1')));
    await tester.tap(find.byKey(const ValueKey('full-p3')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('approve')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Khoản: MA-p1, MA-p3\n'), findsOneWidget);
    // Hộp đang mở: nút Duyệt bị khoá, không mở hộp thứ hai với mã mới.
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('approve')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('bấm Duyệt hai lần trong một khung hình chỉ mở một hộp', (
    tester,
  ) async {
    await _pump(tester, _FakeReviews([_item('p1')]));
    await tester.tap(find.byKey(const ValueKey('full-p1')));
    await tester.pump();
    // Gọi thẳng onPressed: tap() lần hai bị Navigator chặn con trỏ, còn phím
    // Enter hay trợ năng thì không.
    final approve = tester
        .widget<FilledButton>(find.byKey(const ValueKey('approve')))
        .onPressed!;
    approve();
    approve();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('confirm')), findsOneWidget);
  });

  testWidgets('số phải nhận đổi sau khi tải lại thì bỏ chọn khoản đó', (
    tester,
  ) async {
    final api = _FakeReviews([_item('p1'), _item('p2')]);
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('full-p1')));
    await tester.tap(find.byKey(const ValueKey('full-p2')));
    await tester.pump();
    api.items = [_item('p1', expected: 400000, amount: 500000), _item('p2')];
    await tester.tap(find.byKey(const ValueKey('reload')));
    await tester.pumpAndSettle();
    expect(find.textContaining('đã bỏ chọn: MA-p1'), findsOneWidget);
    expect(find.text('Duyệt 1 khoản'), findsOneWidget);
    await _approveAndConfirm(tester);
    expect(api.sent, [
      ['p2 500000 matched'],
    ]);
  });

  testWidgets('người khác vừa duyệt: tải lại, bỏ chọn khoản đã đổi', (
    tester,
  ) async {
    final api = _ChangedReviews(
      [
        _item('p1', status: 'reviewed', reviewedAt: DateTime.utc(2026, 12, 16)),
        _item('p2', status: 'reviewed', reviewedAt: DateTime.utc(2026, 12, 16)),
      ],
      [
        _item('p1', status: 'reviewed', reviewedAt: DateTime.utc(2026, 12, 17)),
        _item('p2', status: 'reviewed', reviewedAt: DateTime.utc(2026, 12, 16)),
      ],
    );
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('full-p1')));
    await tester.tap(find.byKey(const ValueKey('full-p2')));
    await tester.pump();
    await _approveAndConfirm(tester);

    expect(api.queries, hasLength(2));
    expect(find.text('Có khoản vừa được duyệt từ nơi khác.'), findsOneWidget);
    expect(find.textContaining('đã bỏ chọn: MA-p1.'), findsOneWidget);
    expect(find.text('Duyệt 1 khoản'), findsOneWidget);
    expect(find.byKey(const ValueKey('resend-pending')), findsNothing);
  });

  testWidgets('chỉ báo còn khoản khác khi máy chủ nói danh sách bị cắt', (
    tester,
  ) async {
    final api = _FakeReviews([_item('p1')]);
    await _pump(tester, api);
    expect(find.byKey(const ValueKey('review-limit')), findsNothing);
    api.items = [for (var i = 0; i < 500; i++) _item('p$i')];
    await tester.tap(find.byKey(const ValueKey('reload')));
    await tester.pumpAndSettle();
    // Đủ 500 nhưng không bị cắt.
    expect(find.byKey(const ValueKey('review-limit')), findsNothing);

    api
      ..items = [_item('p1'), _item('p2')]
      ..truncated = true;
    await tester.tap(find.byKey(const ValueKey('reload')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chỉ hiện 2 khoản cũ nhất'), findsOneWidget);
  });

  testWidgets('duyệt xong ở lọc Đã duyệt thì xoá lựa chọn', (tester) async {
    final api = _KeepReviews([_item('p1', status: 'reviewed')]);
    await _pump(tester, api);
    await tester.tap(find.byKey(const ValueKey('filter-reviewed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('full-p1')));
    await tester.pump();
    await _approveAndConfirm(tester);
    expect(api.sent, hasLength(1));
    expect(find.byKey(const ValueKey('review-p1')), findsOneWidget);
    expect(find.text('Duyệt'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('approve')))
          .onPressed,
      isNull,
    );
  });

  group('AuthController.refreshStaff', () {
    late List<Completer<http.Response>> pending;
    late AuthController auth;

    Map<String, Object?> me(List<String> permissions, {String id = 'me'}) => {
      'id': id,
      'displayName': 'A',
      'mustChangePassword': false,
      'role': 'receptionist',
      'permissions': permissions,
    };

    http.Response json(Object body, [int status = 200]) =>
        http.Response.bytes(utf8.encode(jsonEncode(body)), status);

    setUp(() async {
      pending = [];
      auth = AuthController(
        api: ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient((request) async {
            if (request.url.path == '/auth/login') {
              return json({
                'token': 't',
                'expiresAt': '2999-01-01T00:00:00Z',
                'staff': me(['approve_payments']),
              });
            }
            final c = Completer<http.Response>();
            pending.add(c);
            return c.future;
          }),
        ),
        storage: MemoryStorage(),
      );
      await auth.login(hotelCode: 'H', staffCode: 'S', password: 'p');
      expect(auth.staff!.canApprovePayments, isTrue);
    });

    test('bị thu quyền thì mất nút', () async {
      final f = auth.refreshStaff();
      await Future<void>.delayed(Duration.zero);
      pending.single.complete(json(me([])));
      await f;
      expect(auth.staff!.canApprovePayments, isFalse);
      expect(auth.status, AuthStatus.signedIn);
    });

    test('lỗi mạng hay 5xx giữ phiên, không đổi tài khoản', () async {
      final f = auth.refreshStaff();
      await Future<void>.delayed(Duration.zero);
      pending.single.completeError(Exception('offline'));
      await f;
      final g = auth.refreshStaff();
      await Future<void>.delayed(Duration.zero);
      pending.last.complete(json({'statusCode': 503}, 503));
      await g;
      expect(auth.status, AuthStatus.signedIn);
      expect(auth.staff!.canApprovePayments, isTrue);
    });

    test('401 thì đăng xuất', () async {
      final f = auth.refreshStaff();
      await Future<void>.delayed(Duration.zero);
      pending.single.complete(json({'statusCode': 401}, 401));
      await f;
      expect(auth.status, AuthStatus.signedOut);
      expect(auth.staff, isNull);
    });

    test('đăng xuất trong lúc chờ: không vào lại, không giữ quyền', () async {
      final f = auth.refreshStaff();
      await Future<void>.delayed(Duration.zero);
      await auth.expireSession();
      pending.single.complete(json(me(['approve_payments'])));
      await f;
      expect(auth.status, AuthStatus.signedOut);
      expect(auth.staff, isNull);
    });

    test('phản hồi của người khác thì bỏ qua', () async {
      final f = auth.refreshStaff();
      await Future<void>.delayed(Duration.zero);
      pending.single.complete(json(me([], id: 'other')));
      await f;
      expect(auth.staff!.id, 'me');
      expect(auth.staff!.canApprovePayments, isTrue);
    });
  });

  group('nút trên màn chính', () {
    Future<void> openShell(
      WidgetTester tester,
      String role, {
      List<String> loginPermissions = const [],
      List<String> mePermissions = const [],
    }) async {
      final staff = {
        'id': 'me',
        'displayName': 'A',
        'mustChangePassword': false,
        'role': role,
      };
      final auth = AuthController(
        api: ApiClient(
          Uri.parse('https://api.example/'),
          client: MockClient((request) async {
            final body = request.url.path == '/auth/login'
                ? {
                    'token': 't',
                    'expiresAt': '2999-01-01T00:00:00Z',
                    'staff': {...staff, 'permissions': loginPermissions},
                  }
                : {...staff, 'permissions': mePermissions};
            return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
          }),
        ),
        storage: MemoryStorage(),
      );
      await auth.login(hotelCode: 'H', staffCode: 'S', password: 'p');
      final store = FrontDeskStore(
        FakeApi(),
        clock: () => DateTime.utc(2026, 12, 15),
      );
      await store.refresh();
      tester.view
        ..physicalSize = const Size(1600, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeShell(
            store: store,
            auth: auth,
            ring: () {},
            paymentReviewsApi: _FakeReviews([]),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    final button = find.byKey(const ValueKey('paymentReviews'));

    testWidgets('Chủ thấy và mở được màn duyệt', (tester) async {
      await openShell(tester, 'owner');
      expect(button, findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byType(PaymentReviewScreen), findsOneWidget);
    });

    testWidgets('chưa được cấp thì không thấy', (tester) async {
      await openShell(tester, 'manager');
      expect(button, findsNothing);
    });

    testWidgets('được cấp: đăng nhập chưa biết, hỏi auth/me rồi hiện', (
      tester,
    ) async {
      await openShell(
        tester,
        'receptionist',
        mePermissions: ['approve_payments'],
      );
      expect(button, findsOneWidget);
    });
  });
}
