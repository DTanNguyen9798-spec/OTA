import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:partner_app/data/front_desk_channel.dart';

import 'fake_api.dart';

void main() {
  late List<FakeLink> links;
  late int changes;
  late int ended;
  String? token;

  setUp(() {
    links = [];
    changes = 0;
    ended = 0;
    token = 'T';
  });

  /// Cho tin tới nơi mà không chạy đồng hồ.
  Future<void> flush(WidgetTester tester) => tester.pump();

  Future<void> wait(WidgetTester tester, int seconds) =>
      tester.pump(Duration(seconds: seconds));

  Future<FrontDeskChannel> open(WidgetTester tester) async {
    final channel = FrontDeskChannel(
      url: Uri.parse('wss://api.example/front-desk'),
      token: () => token,
      onChange: () => changes++,
      onSessionEnded: () => ended++,
      connect: (_) {
        final link = FakeLink();
        links.add(link);
        return link;
      },
    )..start();
    addTearDown(channel.dispose);
    return channel;
  }

  testWidgets('gửi token trong tin đầu tiên, `ready` thì tải lại', (
    tester,
  ) async {
    await open(tester);
    expect(jsonDecode(links.single.sent.single), {
      'event': 'auth',
      'data': {'token': 'T'},
    });

    links.single.push('ready', {'heartbeatSeconds': 25});
    await flush(tester);
    expect(changes, 1);
  });

  testWidgets('hết hạn mức tin thì tải lại; sự kiện lạ thì bỏ qua', (
    tester,
  ) async {
    await open(tester);
    links.single
      ..push('alert.daily_limit_reached', {})
      ..push('something.else', {});
    await flush(tester);
    expect(changes, 1);
  });

  testWidgets('quầy khác bấm "Đã dọn xong" (rooms.changed) thì tải lại', (
    tester,
  ) async {
    await open(tester);
    links.single.push('rooms.changed', {});
    await flush(tester);
    expect(changes, 1);
  });

  testWidgets('mọi sự kiện đơn đều tải lại, tin gửi lại thì bỏ', (
    tester,
  ) async {
    await open(tester);
    links.single
      ..order('booking.confirmed', '1')
      ..order('booking.confirmed', '1')
      ..order('booking.held', '2')
      ..order('booking.cancelled', '3')
      ..order('booking.expired', '4')
      ..order('booking.acknowledged', '5')
      // Quầy khác cho nhận, trả, chuyển phòng: tải lại để thấy phòng đổi.
      ..order('booking.checked_in', '7')
      ..order('booking.checked_out', '8')
      ..order('booking.room_moved', '9')
      // Đơn cũ outbox gửi bù: máy chủ còn chờ nhận thì tải lại sẽ reo.
      ..order('booking.confirmed', '6', age: 3600);
    await flush(tester);

    expect(changes, 9);
  });

  testWidgets('tin lạ hoặc hỏng thì bỏ qua', (tester) async {
    await open(tester);
    links.single
      ..raw('không phải JSON')
      ..raw('[]')
      ..raw(<int>[1, 2])
      ..push('gi.do');
    await flush(tester);

    expect(changes, 0);
  });

  testWidgets('rớt thì nối lại giãn dần, `ready` thì tính lại từ đầu', (
    tester,
  ) async {
    await open(tester);
    links.last.serverClose(1006);
    await flush(tester);
    await wait(tester, 1);
    expect(links, hasLength(2));

    links.last.serverClose(1011);
    await flush(tester);
    await wait(tester, 1);
    expect(links, hasLength(2));
    await wait(tester, 1);
    expect(links, hasLength(3));

    links.last.push('ready', {'heartbeatSeconds': 25});
    await flush(tester);
    links.last.serverClose(1006);
    await flush(tester);
    await wait(tester, 1);
    expect(links, hasLength(4));
  });

  testWidgets('máy chủ chết lâu thì giãn tới 30 giây rồi giữ nhịp đó', (
    tester,
  ) async {
    await open(tester);
    for (final delay in [1, 2, 4, 8, 16, 30, 30]) {
      final count = links.length;
      links.last.serverClose(1006);
      await flush(tester);
      await wait(tester, delay - 1);
      expect(links, hasLength(count));
      await wait(tester, 1);
      expect(links, hasLength(count + 1));
    }
  });

  testWidgets('im lặng quá hai nhịp thì tự nối lại', (tester) async {
    await open(tester);
    links.single.push('ready', {'heartbeatSeconds': 25});
    await flush(tester);

    await wait(tester, 40);
    links.single.push('heartbeat');
    await flush(tester);
    await wait(tester, 54);
    expect(links, hasLength(1));

    await wait(tester, 1);
    await wait(tester, 1);
    expect(links.first.closedByApp, isTrue);
    expect(links, hasLength(2));
  });

  testWidgets('không nhận được `ready` thì bỏ, nối lại', (tester) async {
    await open(tester);
    await wait(tester, 10);
    await wait(tester, 1);

    expect(links.first.closedByApp, isTrue);
    expect(links, hasLength(2));
  });

  testWidgets('4401: báo hết phiên, không nối lại', (tester) async {
    await open(tester);
    links.single.serverClose(4401, 'session_ended');
    await flush(tester);
    await wait(tester, 120);

    expect(ended, 1);
    expect(links, hasLength(1));
  });

  testWidgets('4401 do đăng nhập chậm thì nối lại', (tester) async {
    await open(tester);
    links.single.serverClose(4401, 'auth_timeout');
    await flush(tester);
    await wait(tester, 1);

    expect(ended, 0);
    expect(links, hasLength(2));
  });

  testWidgets('4403: tải lại để biết lý do, không nối lại', (tester) async {
    await open(tester);
    links.single.serverClose(4403, 'forbidden');
    await flush(tester);
    await wait(tester, 120);

    expect(changes, 1);
    expect(ended, 0);
    expect(links, hasLength(1));
  });

  testWidgets('đóng thì ngắt kết nối và không nối lại', (tester) async {
    final channel = await open(tester);
    links.single.serverClose(1006);
    await flush(tester);
    channel.dispose();
    await wait(tester, 120);

    expect(links, hasLength(1));
    expect(links.single.closedByApp, isTrue);
  });

  testWidgets('chưa đăng nhập thì không nối', (tester) async {
    token = null;
    await open(tester);

    expect(links, isEmpty);
  });
}
