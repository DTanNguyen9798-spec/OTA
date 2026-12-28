/// DỮ LIỆU GIẢ cho test.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:partner_app/data/api_client.dart';
import 'package:partner_app/data/front_desk_api.dart';
import 'package:partner_app/data/front_desk_channel.dart';
import 'package:partner_app/data/models.dart';
import 'package:partner_app/data/session.dart';

const standard = RoomType('STANDARD');
const deluxe = RoomType('DELUXE');

const r101 = Room(id: 'r101', code: '101', type: deluxe);
const r102 = Room(id: 'r102', code: '102', type: standard);
const r202 = Room(id: 'r202', code: '202', type: standard);

Stay stay(
  String id,
  DateTime startsAt,
  DateTime endsAt, {
  Room? room,
  StayStatus status = StayStatus.reserved,
  DateTime? occupiedUntil,
}) => Stay(
  id: id,
  type: standard,
  stayType: StayType.hour,
  startsAt: startsAt,
  endsAt: endsAt,
  roomId: room?.id,
  roomCode: room?.code,
  status: status,
  checkedInAt: status == StayStatus.checkedIn ? startsAt : null,
  checkedOutAt: status == StayStatus.checkedOut ? endsAt : null,
  occupiedUntil: occupiedUntil,
);

Booking booking(
  String id,
  List<Stay> stays, {
  BookingStatus status = BookingStatus.confirmed,
  String? nickname,
  DateTime? waitingSince,
  String? checkinCode,
  String channel = 'Zalo',
  String? channelCode,
  bool? channelIsMessaging,
}) => Booking(
  id: id,
  code: 'MA-$id',
  channel: channel,
  channelCode: channelCode,
  channelIsMessaging: channelIsMessaging,
  createdAt: stays.first.startsAt,
  stays: stays,
  status: status,
  nickname: nickname,
  waitingSince: waitingSince,
  checkinCode: checkinCode,
);

const g2jChannel = SaleChannel(code: 'g2j', name: 'G2J', hasExternalCode: true);
const zaloChannel = SaleChannel(
  code: 'zalo',
  name: 'Zalo',
  hasExternalCode: false,
);

class FakeApi implements FrontDeskApi {
  FakeApi({
    List<Room>? rooms,
    List<Booking>? bookings,
    List<SaleChannel>? channels,
  }) : roomList = rooms ?? [r101, r102, r202],
       bookingList = bookings ?? [],
       channelList = channels ?? [g2jChannel, zaloChannel];

  final List<Room> roomList;
  final List<Booking> bookingList;

  /// Kênh đang bật trên máy chủ.
  final List<SaleChannel> channelList;

  /// Đặt khác `null` để tải danh sách kênh hỏng (riêng, không ảnh hưởng [loadFailure]).
  ApiException? channelFailure;
  final calls = <String>[];

  /// Máy chủ gợi ý phòng theo id lượt ở.
  final suggestions = <String, List<String>>{};
  ApiException? suggestionFailure;

  /// Lượt ở đã được hỏi gợi ý. Tách khỏi [calls] vì đây chỉ là đọc.
  final suggestedFor = <String>[];

  /// Đặt khác `null` để các lần gọi sau đó hỏng.
  ApiException? loadFailure;
  ApiException? actionFailure;

  @override
  Future<List<Room>> rooms() async {
    if (loadFailure case final failure?) throw failure;
    return [...roomList];
  }

  @override
  Future<List<Booking>> bookings(DateTime from, DateTime to) async {
    if (loadFailure case final failure?) throw failure;
    return [...bookingList];
  }

  /// Đơn máy chủ có nhưng không trả trong danh sách (đã quá khoảng ngày app tải).
  /// Thao tác trên các đơn này chỉ ghi vào [calls]; test tự đổi bản trong đây.
  final oldBookings = <String, Booking>{};

  /// Lỗi riêng của tải một đơn (ưu tiên hơn [loadFailure]).
  ApiException? bookingFailure;

  /// Khác `null` thì tải một đơn chờ tới khi future này xong.
  Future<void>? bookingGate;

  /// Đơn đã tải riêng. Tách khỏi [calls] vì đây chỉ là đọc.
  final bookingAsked = <String>[];

  @override
  Future<Booking> bookingById(String bookingId) async {
    bookingAsked.add(bookingId);
    if (bookingGate case final gate?) await gate;
    if (bookingFailure ?? loadFailure case final failure?) throw failure;
    return oldBookings[bookingId] ??
        bookingList.where((b) => b.id == bookingId).firstOrNull ??
        (throw const ApiException('Không tìm thấy booking', statusCode: 404));
  }

  /// `limitReached` của máy chủ; [alertStatusFailure] khác `null` thì tải hỏng.
  bool limitReached = false;
  Object? alertStatusFailure;

  @override
  Future<bool> backupAlertsPaused() async {
    if (alertStatusFailure case final failure?) throw failure;
    return limitReached;
  }

  @override
  Future<List<SaleChannel>> channels() async {
    if (channelFailure case final failure?) throw failure;
    return [...channelList];
  }

  Future<void> _record(String call, [void Function()? apply]) async {
    calls.add(call);
    if (actionFailure case final failure?) throw failure;
    apply?.call();
  }

  void _setStay(String stayId, StayStatus status, [String? roomId]) {
    for (var i = 0; i < bookingList.length; i++) {
      final b = bookingList[i];
      bookingList[i] = booking(
        b.id,
        [
          for (final s in b.stays)
            s.id != stayId
                ? s
                : stay(
                    s.id,
                    s.startsAt,
                    s.endsAt,
                    status: status,
                    room: roomList
                        .where((r) => r.id == (roomId ?? s.roomId))
                        .firstOrNull,
                  ),
        ],
        status: b.status,
        nickname: b.nickname,
        waitingSince: b.waitingSince,
        channel: b.channel,
        channelCode: b.channelCode,
      );
    }
  }

  /// Hạng phòng và số phòng còn trống mà máy chủ trả cho mọi khung giờ.
  List<RoomTypeAvailability> availabilityList = [
    const RoomTypeAvailability(
      roomTypeId: 'rt-std',
      code: 'STANDARD',
      name: 'Standard',
      available: 2,
    ),
    const RoomTypeAvailability(
      roomTypeId: 'rt-dlx',
      code: 'DELUXE',
      name: 'Deluxe',
      available: 0,
    ),
  ];
  ApiException? availabilityFailure;

  /// Khung giờ đã hỏi phòng trống. Tách khỏi [calls] vì đây chỉ là đọc.
  final availabilityAsked = <(DateTime, DateTime)>[];

  /// Lỗi riêng của giữ chỗ, xác nhận (ưu tiên hơn [actionFailure]).
  ApiException? holdFailure;
  ApiException? confirmFailure;

  /// Khác `null` thì giữ chỗ chờ tới khi future này xong (mạng chậm).
  Future<void>? holdGate;

  /// Chạy trước khi máy chủ giả xử lý xác nhận.
  void Function(String bookingId)? beforeConfirm;

  /// Máy chủ vẫn ghi dù trả lỗi (mất mạng sau khi đã ghi).
  bool failAfterWrite = false;
  int _holds = 0;

  @override
  Future<List<RoomTypeInventory>> inventory(
    DateTime startsAt,
    DateTime endsAt,
  ) async {
    inventoryAsked.add((startsAt, endsAt));
    if (inventoryFailure case final failure?) throw failure;
    return inventoryList;
  }

  final List<(DateTime, DateTime)> inventoryAsked = [];
  List<RoomTypeInventory> inventoryList = [];
  Object? inventoryFailure;

  @override
  Future<List<RoomTypeAvailability>> availability(
    DateTime startsAt,
    DateTime endsAt,
  ) async {
    availabilityAsked.add((startsAt, endsAt));
    if (availabilityFailure case final failure?) throw failure;
    return [...availabilityList];
  }

  @override
  Future<HeldBooking> hold({
    required String channelCode,
    required List<String> roomTypeIds,
    required StayType stayType,
    required DateTime startsAt,
    required DateTime endsAt,
    String? nickname,
  }) async {
    calls.add(
      'hold $channelCode ${roomTypeIds.join('+')} ${stayType.wire} '
      '${startsAt.toIso8601String()} ${endsAt.toIso8601String()} $nickname',
    );
    if (holdGate case final gate?) await gate;
    final failure = holdFailure ?? actionFailure;
    if (failure != null && !failAfterWrite) throw failure;
    final id = 'h${++_holds}';
    bookingList.add(
      Booking(
        id: id,
        code: 'MA-$id',
        channel: channelCode,
        channelCode: channelCode,
        createdAt: startsAt,
        status: BookingStatus.held,
        nickname: nickname,
        stays: [
          for (final (i, roomTypeId) in roomTypeIds.indexed)
            Stay(
              id: '$id-${i + 1}',
              type: RoomType(
                availabilityList
                    .firstWhere((t) => t.roomTypeId == roomTypeId)
                    .code,
              ),
              stayType: stayType,
              startsAt: startsAt,
              endsAt: endsAt,
            ),
        ],
      ),
    );
    if (failure != null) throw failure;
    return HeldBooking(
      bookingId: id,
      code: 'MA-$id',
      expiresAt: DateTime.utc(2026, 12, 12, 15, 10),
    );
  }

  /// Đổi trạng thái đơn như máy chủ.
  void setStatus(String bookingId, BookingStatus status) {
    final i = bookingList.indexWhere((b) => b.id == bookingId);
    final b = bookingList[i];
    bookingList[i] = Booking(
      id: b.id,
      code: b.code,
      channel: b.channel,
      channelCode: b.channelCode,
      createdAt: b.createdAt,
      status: status,
      nickname: b.nickname,
      stays: b.stays,
    );
  }

  @override
  Future<void> walkIn({
    required String roomId,
    required StayType stayType,
    required DateTime endsAt,
    String? nickname,
  }) => _record('walkIn $roomId ${stayType.wire} $nickname', () {
    bookingList.add(
      booking('new', [
        stay(
          'new-1',
          endsAt.subtract(const Duration(hours: 2)),
          endsAt,
          room: roomList.firstWhere((r) => r.id == roomId),
          status: StayStatus.checkedIn,
        ),
      ], nickname: nickname),
    );
  });

  @override
  Future<void> acknowledge(String bookingId) =>
      _record('acknowledge $bookingId', () => stopWaiting(bookingId));

  /// Máy chủ không còn chờ ai nhận đơn này.
  void stopWaiting(String bookingId) {
    final i = bookingList.indexWhere((b) => b.id == bookingId);
    final b = bookingList[i];
    bookingList[i] = booking(
      b.id,
      b.stays,
      status: b.status,
      nickname: b.nickname,
      channel: b.channel,
      channelCode: b.channelCode,
    );
  }

  @override
  Future<void> confirm(String bookingId, {String? externalCode}) async {
    calls.add('confirm $bookingId $externalCode');
    beforeConfirm?.call(bookingId);
    final failure = confirmFailure ?? actionFailure;
    if (failure != null && !failAfterWrite) throw failure;
    if (bookingList.any((b) => b.id == bookingId)) {
      setStatus(bookingId, BookingStatus.confirmed);
    }
    if (failure != null) throw failure;
  }

  @override
  Future<void> addExternalCode(String bookingId, String externalCode) =>
      _record('external-code $bookingId $externalCode', () {
        final i = bookingList.indexWhere((b) => b.id == bookingId);
        if (i < 0) return;
        final b = bookingList[i];
        bookingList[i] = Booking(
          id: b.id,
          code: b.code,
          channel: b.channel,
          channelCode: b.channelCode,
          createdAt: b.createdAt,
          status: b.status,
          nickname: b.nickname,
          stays: b.stays,
          externalCode: externalCode,
        );
      });

  /// Lỗi riêng của đánh dấu không hoàn tiền (ưu tiên hơn [actionFailure]); theo
  /// [failAfterWrite] như xác nhận.
  ApiException? nonRefundableFailure;

  /// Khác `null`: đơn thuộc kỳ đối soát đã qua, đòi xác nhận.
  String? endedPeriodMessage;

  @override
  Future<void> setNonRefundable(
    String bookingId,
    bool nonRefundable, {
    bool confirmEndedPeriod = false,
  }) async {
    calls.add(
      'non-refundable $bookingId $nonRefundable'
      '${confirmEndedPeriod ? ' ended' : ''}',
    );
    if (endedPeriodMessage case final message? when !confirmEndedPeriod) {
      throw ApiException(
        message,
        statusCode: 409,
        errorCode: 'settlement_period_ended',
      );
    }
    final failure = nonRefundableFailure ?? actionFailure;
    if (failure != null && !failAfterWrite) throw failure;
    final i = bookingList.indexWhere((b) => b.id == bookingId);
    if (i >= 0) {
      final b = bookingList[i];
      bookingList[i] = Booking(
        id: b.id,
        code: b.code,
        channel: b.channel,
        channelCode: b.channelCode,
        channelIsMessaging: b.channelIsMessaging,
        createdAt: b.createdAt,
        status: b.status,
        nickname: b.nickname,
        stays: b.stays,
        externalCode: b.externalCode,
        confirmedAt: b.confirmedAt,
        nonRefundable: nonRefundable,
      );
    }
    if (failure != null) throw failure;
  }

  @override
  Future<void> setCancelledBy(
    String bookingId,
    CancelledBy by, {
    bool confirmEndedPeriod = false,
  }) async {
    calls.add(
      'cancelled-by $bookingId ${by.name}${confirmEndedPeriod ? ' ended' : ''}',
    );
    if (endedPeriodMessage case final message? when !confirmEndedPeriod) {
      throw ApiException(
        message,
        statusCode: 409,
        errorCode: 'settlement_period_ended',
      );
    }
    if (actionFailure case final failure?) throw failure;
  }

  @override
  Future<void> cancel(
    String bookingId, {
    CancelledBy? by,
    bool confirmEndedPeriod = false,
  }) => _record('cancel $bookingId${by == null ? '' : ' ${by.name}'}'
      '${confirmEndedPeriod ? ' ended' : ''}', () {
    if (endedPeriodMessage case final message?
        when by != null && !confirmEndedPeriod) {
      throw ApiException(
        message,
        statusCode: 409,
        errorCode: 'settlement_period_ended',
      );
    }
    if (bookingList.any((b) => b.id == bookingId)) {
      setStatus(bookingId, BookingStatus.cancelled);
    }
  });

  ApiException? releaseFailure;

  /// Đặt thì lệnh bỏ giữ chỗ chờ tới khi hoàn tất.
  Completer<void>? releaseGate;

  @override
  Future<BookingStatus> releaseHold(String bookingId) async {
    calls.add('release $bookingId');
    if (releaseGate case final gate?) await gate.future;
    if (releaseFailure case final failure?) throw failure;
    final b = bookingList.firstWhere((b) => b.id == bookingId);
    if (b.status != BookingStatus.held) return b.status;
    setStatus(bookingId, BookingStatus.cancelled);
    return BookingStatus.cancelled;
  }

  @override
  Future<void> assign(String stayId, String roomId) => _record(
    'assign $stayId $roomId',
    () => _setStay(stayId, StayStatus.reserved, roomId),
  );

  @override
  Future<List<String>> suggestedRoomIds(String stayId) async {
    suggestedFor.add(stayId);
    if (suggestionFailure case final failure?) throw failure;
    return [...?suggestions[stayId]];
  }

  @override
  Future<void> checkIn(String stayId, String roomId) => _record(
    'checkIn $stayId $roomId',
    () => _setStay(stayId, StayStatus.checkedIn, roomId),
  );

  /// Máy chủ báo dọn gấp khi trả phòng (câu 103: A).
  bool checkOutRush = false;

  @override
  Future<bool> checkOut(String stayId) async {
    await _record('checkOut $stayId', () {
      _setStay(stayId, StayStatus.checkedOut);
      final roomId = bookingList
          .expand((b) => b.stays)
          .firstWhere((s) => s.id == stayId)
          .roomId;
      _setCleaning(
        roomId,
        RoomCleaning(
          stayId: stayId,
          vacatedAt: DateTime.utc(2026, 12, 12, 15),
          rush: checkOutRush,
        ),
      );
    });
    return checkOutRush;
  }

  /// Đặt nhắc "Chưa dọn" của phòng như máy chủ.
  void _setCleaning(String? roomId, RoomCleaning? cleaning) {
    final i = roomList.indexWhere((r) => r.id == roomId);
    if (i < 0) return;
    final r = roomList[i];
    roomList[i] = Room(
      id: r.id,
      code: r.code,
      type: r.type,
      active: r.active,
      cleaning: cleaning,
    );
  }

  @override
  Future<void> markCleaned(String roomId, String stayId) =>
      _record('cleaned $roomId $stayId', () {
        final room = roomList.firstWhere((r) => r.id == roomId);
        if (room.cleaning?.stayId == stayId) _setCleaning(roomId, null);
      });

  @override
  Future<void> move(String stayId, String roomId) =>
      _record('move $stayId $roomId');

  @override
  Future<void> extend(String stayId, DateTime endsAt) =>
      _record('extend $stayId ${endsAt.toIso8601String()}');

  @override
  Future<void> markNoShow(String stayId) => _record('noShow $stayId');

  /// Như máy chủ: kỳ đã qua thì báo [endedPeriodMessage] tới khi gửi kèm xác nhận.
  @override
  Future<void> completeStay(
    String stayId, {
    required String roomId,
    required String reason,
    bool confirmEndedPeriod = false,
  }) async {
    if (endedPeriodMessage case final message? when !confirmEndedPeriod) {
      calls.add('stayed $stayId $roomId $reason');
      throw ApiException(
        message,
        statusCode: 409,
        errorCode: 'settlement_period_ended',
      );
    }
    await _record(
      'stayed $stayId $roomId $reason${confirmEndedPeriod ? ' ended' : ''}',
      () => _setStay(stayId, StayStatus.checkedOut, roomId),
    );
  }

  /// Ghi giờ mới như máy chủ. [failAfterWrite] thì ghi rồi mới báo lỗi.
  @override
  Future<void> amend(
    String stayId, {
    required String reason,
    DateTime? startsAt,
    DateTime? endsAt,
    bool confirmEndedPeriod = false,
  }) async {
    calls.add(
      'amend $stayId $reason ${startsAt?.toIso8601String()} '
      '${endsAt?.toIso8601String()}${confirmEndedPeriod ? ' ended' : ''}',
    );
    if (endedPeriodMessage case final message? when !confirmEndedPeriod) {
      throw ApiException(
        message,
        statusCode: 409,
        errorCode: 'settlement_period_ended',
      );
    }
    final failure = actionFailure;
    if (failure != null && !failAfterWrite) throw failure;
    for (var i = 0; i < bookingList.length; i++) {
      final b = bookingList[i];
      bookingList[i] = Booking(
        id: b.id,
        code: b.code,
        channel: b.channel,
        channelCode: b.channelCode,
        channelIsMessaging: b.channelIsMessaging,
        createdAt: b.createdAt,
        status: b.status,
        nickname: b.nickname,
        stays: [
          for (final s in b.stays)
            s.id != stayId
                ? s
                : Stay(
                    id: s.id,
                    type: s.type,
                    stayType: s.stayType,
                    startsAt: startsAt ?? s.startsAt,
                    endsAt: endsAt ?? s.endsAt,
                    roomId: s.roomId,
                    roomCode: s.roomCode,
                    status: s.status,
                    checkedInAt: s.checkedInAt,
                    checkedOutAt: s.checkedOutAt,
                  ),
        ],
      );
    }
    if (failure != null) throw failure;
  }
}

class MemoryStorage implements SessionStorage {
  MemoryStorage([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> delete() async => value = null;
}

/// Kết nối giả: test đóng vai máy chủ.
class FakeLink implements FrontDeskLink {
  final _incoming = StreamController<Object?>();
  final sent = <String>[];
  bool closedByApp = false;

  @override
  int? closeCode;

  @override
  String? closeReason;

  @override
  Stream<Object?> get messages => _incoming.stream;

  @override
  void send(String text) => sent.add(text);

  @override
  void close() => closedByApp = true;

  void push(String event, [Map<String, Object?> data = const {}]) =>
      _incoming.add(jsonEncode({'event': event, 'data': data}));

  void order(
    String event,
    String eventId, {
    String bookingId = 'b1',
    int age = 0,
  }) => push(event, {
    'eventId': eventId,
    'bookingId': bookingId,
    'createdAt': '2026-12-14T03:00:00.000Z',
    'ageSeconds': age,
  });

  void raw(Object? message) => _incoming.add(message);

  void serverClose(int code, [String reason = '']) {
    closeCode = code;
    closeReason = reason;
    _incoming.close();
  }
}

/// Route chứa [screen] có đang chặn đóng (`PopScope`) không.
bool blocksPop(WidgetTester tester, Type screen) =>
    ModalRoute.of(tester.element(find.byType(screen)))!.popDisposition ==
    RoutePopDisposition.doNotPop;
