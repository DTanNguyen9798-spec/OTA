/// Chạy `WebSocketLink` thật với một máy chủ tại máy, để biết thư viện báo mã
/// đóng và lỗi nối đúng như `FrontDeskChannel` chờ đợi.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:partner_app/data/front_desk_channel.dart';

void main() {
  late HttpServer server;

  Uri url(int port) => Uri.parse('ws://127.0.0.1:$port/front-desk');

  setUp(() async => server = await HttpServer.bind('127.0.0.1', 0));
  tearDown(() => server.close(force: true));

  test('gửi ngay khi chưa nối xong vẫn tới, đọc được mã đóng', () async {
    final received = Completer<Object?>();
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((message) {
        received.complete(message);
        socket
          ..add('chao')
          ..close(4401, 'session_ended');
      });
    });

    final link = WebSocketLink(url(server.port))..send('xin');
    final messages = await link.messages.toList();

    expect(await received.future, 'xin');
    expect(messages, ['chao']);
    expect(link.closeCode, 4401);
    expect(link.closeReason, 'session_ended');
  });

  test('không nối được thì luồng tin vẫn kết thúc', () async {
    final port = server.port;
    await server.close(force: true);
    final done = Completer<void>();

    final link = WebSocketLink(url(port))..send('xin');
    link.messages.listen((_) {}, onError: (Object _) {}, onDone: done.complete);

    await done.future.timeout(const Duration(seconds: 15));
    link.close();
  });
}
