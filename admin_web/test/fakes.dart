import 'dart:async';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/data/session.dart';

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

/// Máy chủ quản trị giả, giữ trạng thái trong bộ nhớ.
class FakeAdminApi implements AdminApi {
  bool anonymous = true;
  final areaList = <Area>[];
  final channelList = <Channel>[];
  final calls = <String>[];

  /// Lỗi ném ở lần gọi kế tiếp (rồi tự xoá).
  Object? failNext;

  /// Ghi thật rồi mới ném lỗi (mất mạng lúc chờ phản hồi).
  bool failAfterWrite = false;

  /// Giữ lần gọi ghi tới khi hoàn thành.
  Completer<void>? hold;

  Future<void> _maybeFail({bool write = false}) async {
    if (hold != null) await hold!.future;
    final error = failNext;
    if (error != null && !(write && failAfterWrite)) {
      failNext = null;
      throw error;
    }
  }

  void _afterWrite() {
    final error = failNext;
    if (error != null && failAfterWrite) {
      failNext = null;
      failAfterWrite = false;
      throw error;
    }
  }

  @override
  Future<bool> guestAppAnonymous() async {
    calls.add('get privacy');
    await _maybeFail();
    return anonymous;
  }

  @override
  Future<bool> setGuestAppAnonymous(bool anonymous) async {
    calls.add('set privacy $anonymous');
    await _maybeFail(write: true);
    this.anonymous = anonymous;
    _afterWrite();
    return anonymous;
  }

  /// `MÃ_KS/MÃ_ĐƠN` → số lượt không đến của máy đã đặt đơn; `null` là đơn
  /// không từ app Khách. Không có khoá thì 404 như máy chủ.
  final guestBookings = <String, int?>{};

  @override
  Future<int> unblockGuestDevice({
    required String hotelCode,
    required String bookingCode,
  }) async {
    calls.add('unblock $hotelCode $bookingCode');
    await _maybeFail(write: true);
    final key = '$hotelCode/$bookingCode';
    if (!guestBookings.containsKey(key)) {
      throw const ApiException(
        'Không tìm thấy đơn',
        statusCode: 404,
        errorCode: 'booking_not_found',
      );
    }
    final noShows = guestBookings[key];
    if (noShows == null) {
      throw const ApiException(
        'Đơn này không đặt từ app Khách nên không gắn với máy nào',
        statusCode: 409,
        errorCode: 'not_guest_app_booking',
      );
    }
    guestBookings[key] = 0;
    _afterWrite();
    return noShows;
  }

  /// Mới nhất trước.
  final auditList = <PlatformAuditEntry>[];

  @override
  Future<List<PlatformAuditEntry>> auditLog({String? before}) async {
    calls.add('list audit ${before ?? '-'}');
    await _maybeFail();
    final start = before == null
        ? 0
        : auditList.indexWhere((e) => e.id == before) + 1;
    return auditList.skip(start).take(auditLogPageSize).toList();
  }

  final inboundList = <InboundEmail>[];

  @override
  Future<List<InboundEmail>> inboundEmails(InboundEmailStatus status) async {
    calls.add('list inbound ${status.code}');
    await _maybeFail();
    final handled = status == InboundEmailStatus.handled;
    return [
      for (final email in inboundList)
        if ((email.handledAt != null) == handled) email,
    ];
  }

  MailboxStatus mailbox = (
    stuck: false,
    lastReadAt: null,
    misconfigured: false,
  );

  @override
  Future<MailboxStatus> mailboxStatus() async => mailbox;

  @override
  Future<void> handleInboundEmail(String id) async {
    calls.add('handle inbound $id');
    await _maybeFail(write: true);
    final i = inboundList.indexWhere((e) => e.id == id);
    final old = inboundList[i];
    inboundList[i] = InboundEmail(
      id: old.id,
      receivedAt: old.receivedAt,
      sender: old.sender,
      messageId: old.messageId,
      reason: old.reason,
      handledAt: DateTime(2026, 12, 23, 9, 30),
    );
    _afterWrite();
  }

  @override
  Future<List<Area>> areas() async {
    calls.add('list areas');
    await _maybeFail();
    return [...areaList]..sort(
      (a, b) => a.sortOrder != b.sortOrder
          ? a.sortOrder - b.sortOrder
          : a.name.compareTo(b.name),
    );
  }

  @override
  Future<Area> createArea({
    required String name,
    required int sortOrder,
    AreaCenter center = noAreaCenter,
  }) async {
    calls.add(
      center == noAreaCenter
          ? 'create $name $sortOrder'
          : 'create $name $sortOrder ${center.lat},${center.lng}',
    );
    await _maybeFail(write: true);
    final area = Area(
      id: 'a${areaList.length + 1}',
      name: name,
      sortOrder: sortOrder,
      center: center,
    );
    areaList.add(area);
    _afterWrite();
    return area;
  }

  @override
  Future<Area> updateArea(
    String id, {
    String? name,
    int? sortOrder,
    AreaCenter? center,
  }) async {
    final centerText = center == null ? '' : ' ${center.lat},${center.lng}';
    calls.add('update $id ${name ?? '-'} ${sortOrder ?? '-'}$centerText');
    await _maybeFail(write: true);
    final i = areaList.indexWhere((a) => a.id == id);
    final old = areaList[i];
    final area = Area(
      id: id,
      name: name ?? old.name,
      sortOrder: sortOrder ?? old.sortOrder,
      center: center ?? old.center,
    );
    areaList[i] = area;
    _afterWrite();
    return area;
  }

  /// Mã khu vực đang gắn khách sạn: xoá thì 409 như máy chủ.
  final areasInUse = <String>{};

  @override
  Future<void> deleteArea(String id) async {
    calls.add('delete area $id');
    await _maybeFail(write: true);
    if (areasInUse.contains(id)) {
      throw const ApiException(
        'Khu vực đang có 1 khách sạn gắn, hãy gỡ khu vực khỏi các khách sạn '
        'đó trước khi xoá',
        statusCode: 409,
        errorCode: 'area_in_use',
      );
    }
    areaList.removeWhere((a) => a.id == id);
    _afterWrite();
  }

  final hotelList = <HotelLocation>[];

  @override
  Future<List<HotelLocation>> hotels() async {
    calls.add('list hotels');
    await _maybeFail();
    return [...hotelList];
  }

  @override
  Future<HotelLocation> setHotelLocation(
    String hotelCode,
    AreaCenter? location, {
    String? address,
    String? phone,
  }) async {
    calls.add(
      'locate $hotelCode ${location == null ? 'giữ' : '${location.lat},${location.lng}'}'
      '${address == null ? '' : ' [$address]'}'
      '${phone == null ? '' : ' tel[$phone]'}',
    );
    await _maybeFail(write: true);
    final i = hotelList.indexWhere((h) => h.code == hotelCode);
    final hotel = HotelLocation(
      code: hotelCode,
      name: hotelList[i].name,
      areaName: hotelList[i].areaName,
      location: location ?? hotelList[i].location,
      address: address == null
          ? hotelList[i].address
          : (address.isEmpty ? null : address),
      phone: phone == null
          ? hotelList[i].phone
          : (phone.isEmpty ? null : phone),
    );
    hotelList[i] = hotel;
    _afterWrite();
    return hotel;
  }

  @override
  Future<List<Channel>> channels() async {
    calls.add('list channels');
    await _maybeFail();
    return [...channelList]..sort(
      (a, b) => a.isActive != b.isActive
          ? (a.isActive ? -1 : 1)
          : a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
  }

  @override
  Future<Channel> createChannel({
    required String code,
    required String name,
    required bool hasExternalCode,
    required bool isMessaging,
  }) async {
    calls.add('create channel $code $name $hasExternalCode $isMessaging');
    await _maybeFail(write: true);
    final channel = Channel(
      code: code,
      name: name,
      hasExternalCode: hasExternalCode,
      isMessaging: isMessaging,
      isActive: true,
      system: false,
    );
    channelList.add(channel);
    _afterWrite();
    return channel;
  }

  @override
  Future<Channel> updateChannel(
    String code, {
    String? name,
    bool? isActive,
  }) async {
    calls.add('update channel $code ${name ?? '-'} ${isActive ?? '-'}');
    await _maybeFail(write: true);
    final i = channelList.indexWhere((c) => c.code == code);
    final old = channelList[i];
    final channel = Channel(
      code: code,
      name: name ?? old.name,
      hasExternalCode: old.hasExternalCode,
      isMessaging: old.isMessaging,
      isActive: isActive ?? old.isActive,
      system: old.system,
    );
    channelList[i] = channel;
    _afterWrite();
    return channel;
  }

  /// Mã khách sạn → tên. Mã không có thì trả 404 như máy chủ.
  final termsHotels = <String, String>{};
  String termsToday = '2026-12-17';

  /// Mã khách sạn → các dòng (trường `current` tính lại lúc đọc).
  final termRows = <String, List<ChannelTerms>>{};

  ChannelTerms _withCurrent(List<ChannelTerms> rows, ChannelTerms row) {
    String? latest;
    for (final other in rows) {
      if (other.channelCode == row.channelCode &&
          other.effectiveFrom.compareTo(termsToday) <= 0 &&
          (latest == null || other.effectiveFrom.compareTo(latest) > 0)) {
        latest = other.effectiveFrom;
      }
    }
    return ChannelTerms(
      channelCode: row.channelCode,
      channelName: row.channelName,
      effectiveFrom: row.effectiveFrom,
      commissionBps: row.commissionBps,
      serviceFeeVnd: row.serviceFeeVnd,
      settlementCycle: row.settlementCycle,
      freeCancelMinutes: row.freeCancelMinutes,
      current: row.effectiveFrom == latest,
    );
  }

  String _hotelName(String hotelCode) {
    final name = termsHotels[hotelCode];
    if (name == null) {
      throw const ApiException('Không tìm thấy khách sạn', statusCode: 404);
    }
    return name;
  }

  @override
  Future<HotelChannelTerms> channelTerms(String hotelCode) async {
    calls.add('list terms $hotelCode');
    await _maybeFail();
    final name = _hotelName(hotelCode);
    final rows = termRows[hotelCode] ?? const <ChannelTerms>[];
    final sorted = [...rows]
      ..sort((a, b) {
        final byName = a.channelName.toLowerCase().compareTo(
          b.channelName.toLowerCase(),
        );
        if (byName != 0) return byName;
        final byCode = a.channelCode.compareTo(b.channelCode);
        if (byCode != 0) return byCode;
        return b.effectiveFrom.compareTo(a.effectiveFrom);
      });
    return HotelChannelTerms(
      hotelCode: hotelCode,
      hotelName: name,
      today: termsToday,
      terms: [for (final row in sorted) _withCurrent(rows, row)],
    );
  }

  @override
  Future<ChannelTerms> createChannelTerms(
    String hotelCode, {
    required String channelCode,
    required String effectiveFrom,
    required int? commissionBps,
    required int? serviceFeeVnd,
    required String? settlementCycle,
    required int? freeCancelMinutes,
  }) async {
    calls.add(
      'create terms $hotelCode $channelCode $effectiveFrom $commissionBps '
      '$serviceFeeVnd $settlementCycle $freeCancelMinutes',
    );
    await _maybeFail(write: true);
    _hotelName(hotelCode);
    if (effectiveFrom.compareTo(termsToday) <= 0) {
      throw const ApiException(
        'Điều khoản mới chỉ áp dụng từ ngày mai trở đi',
        statusCode: 409,
        errorCode: 'terms_not_future',
      );
    }
    final rows = termRows.putIfAbsent(hotelCode, () => []);
    if (rows.any(
      (r) => r.channelCode == channelCode && r.effectiveFrom == effectiveFrom,
    )) {
      throw const ApiException(
        'Kênh này đã có điều khoản từ ngày đó, hãy chọn ngày khác',
        statusCode: 409,
        errorCode: 'terms_date_taken',
      );
    }
    final channel = channelList.firstWhere((c) => c.code == channelCode);
    final row = ChannelTerms(
      channelCode: channelCode,
      channelName: channel.name,
      effectiveFrom: effectiveFrom,
      commissionBps: commissionBps,
      serviceFeeVnd: serviceFeeVnd,
      settlementCycle: settlementCycle,
      freeCancelMinutes: freeCancelMinutes,
      current: false,
    );
    rows.add(row);
    _afterWrite();
    return _withCurrent(rows, row);
  }

  /// Mã khách sạn → ánh xạ. Mã không có thì 404 như máy chủ.
  final roomMaps = <String, HotelChannelRoomMap>{};

  HotelChannelRoomMap _roomMap(String hotelCode) {
    final data = roomMaps[hotelCode];
    if (data == null) {
      throw const ApiException('Không tìm thấy khách sạn', statusCode: 404);
    }
    return data;
  }

  ChannelRoomMap _mapRow(
    HotelChannelRoomMap data, {
    required String id,
    required String channelCode,
    required String externalName,
    required String roomTypeCode,
  }) => ChannelRoomMap(
    id: id,
    channelCode: channelCode,
    channelName: channelList.firstWhere((c) => c.code == channelCode).name,
    externalName: externalName,
    roomTypeCode: roomTypeCode,
    roomTypeName: data.roomTypes.firstWhere((t) => t.code == roomTypeCode).name,
  );

  @override
  Future<HotelChannelRoomMap> channelRoomMap(String hotelCode) async {
    calls.add('list maps $hotelCode');
    await _maybeFail();
    final data = _roomMap(hotelCode);
    return HotelChannelRoomMap(
      hotelCode: data.hotelCode,
      hotelName: data.hotelName,
      roomTypes: data.roomTypes,
      maps: [...data.maps],
    );
  }

  @override
  Future<ChannelRoomMap> createChannelRoomMap(
    String hotelCode, {
    required String channelCode,
    required String externalName,
    required String roomTypeCode,
  }) async {
    calls.add('create map $hotelCode $channelCode $externalName $roomTypeCode');
    await _maybeFail(write: true);
    final data = _roomMap(hotelCode);
    if (data.maps.any(
      (m) =>
          m.channelCode == channelCode &&
          m.externalName.toLowerCase() == externalName.toLowerCase(),
    )) {
      throw const ApiException(
        'Tên hạng phòng này của kênh đã khai, hãy sửa dòng đang có',
        statusCode: 409,
        errorCode: 'room_name_taken',
      );
    }
    final row = _mapRow(
      data,
      id: 'm${data.maps.length + 1}',
      channelCode: channelCode,
      externalName: externalName,
      roomTypeCode: roomTypeCode,
    );
    data.maps.add(row);
    _afterWrite();
    return row;
  }

  @override
  Future<ChannelRoomMap> updateChannelRoomMap(
    String hotelCode,
    String id, {
    required String roomTypeCode,
  }) async {
    calls.add('update map $hotelCode $id $roomTypeCode');
    await _maybeFail(write: true);
    final data = _roomMap(hotelCode);
    final i = data.maps.indexWhere((m) => m.id == id);
    final row = _mapRow(
      data,
      id: id,
      channelCode: data.maps[i].channelCode,
      externalName: data.maps[i].externalName,
      roomTypeCode: roomTypeCode,
    );
    data.maps[i] = row;
    _afterWrite();
    return row;
  }

  @override
  Future<void> deleteChannelRoomMap(String hotelCode, String id) async {
    calls.add('delete map $hotelCode $id');
    await _maybeFail(write: true);
    _roomMap(hotelCode).maps.removeWhere((m) => m.id == id);
    _afterWrite();
  }

  final senderList = <ChannelSender>[];

  @override
  Future<List<ChannelSender>> channelSenders() async {
    calls.add('list senders');
    await _maybeFail();
    return [...senderList];
  }

  @override
  Future<ChannelSender> createChannelSender({
    required String channelCode,
    required String address,
    required String dkimDomain,
  }) async {
    calls.add('create sender $channelCode $address $dkimDomain');
    await _maybeFail(write: true);
    if (senderList.any(
      (s) => s.channelCode == channelCode && s.address == address,
    )) {
      throw const ApiException(
        'Địa chỉ này của kênh đã khai, hãy sửa dòng đang có',
        statusCode: 409,
        errorCode: 'sender_taken',
      );
    }
    final sender = ChannelSender(
      id: 's${senderList.length + 1}',
      channelCode: channelCode,
      channelName: channelList.firstWhere((c) => c.code == channelCode).name,
      address: address,
      dkimDomain: dkimDomain,
      isActive: true,
    );
    senderList.add(sender);
    _afterWrite();
    return sender;
  }

  @override
  Future<ChannelSender> updateChannelSender(
    String id, {
    String? dkimDomain,
    bool? isActive,
  }) async {
    calls.add('update sender $id ${dkimDomain ?? '-'} ${isActive ?? '-'}');
    await _maybeFail(write: true);
    final i = senderList.indexWhere((s) => s.id == id);
    final old = senderList[i];
    final sender = ChannelSender(
      id: id,
      channelCode: old.channelCode,
      channelName: old.channelName,
      address: old.address,
      dkimDomain: dkimDomain ?? old.dkimDomain,
      isActive: isActive ?? old.isActive,
    );
    senderList[i] = sender;
    _afterWrite();
    return sender;
  }
}
