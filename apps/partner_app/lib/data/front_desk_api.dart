import 'api_client.dart';
import 'models.dart';
import 'hotel_time.dart';

/// Những gì quầy lễ tân cần từ máy chủ. Lỗi ném [ApiException].
abstract interface class FrontDeskApi {
  Future<List<Room>> rooms();

  /// Booking chạm khoảng [from, to), cộng mọi booking hết giờ mà chưa chốt
  /// và mọi đơn đang chờ nhận.
  Future<List<Booking>> bookings(DateTime from, DateTime to);

  /// Một đơn theo id, kể cả đơn cũ không còn trong [bookings]. Đơn không có hoặc của
  /// khách sạn khác thì máy chủ trả 404.
  Future<Booking> bookingById(String bookingId);

  /// Kênh bán đang bật, theo tên.
  Future<List<SaleChannel>> channels();

  /// Tin nhắn dự phòng đang tắt vì hết hạn mức hôm nay (`limitReached` của
  /// `hotel/alert-settings`). Chuông vẫn reo.
  Future<bool> backupAlertsPaused();

  /// Số phòng còn bán được của từng hạng trong suốt khoảng [startsAt, endsAt).
  Future<List<RoomTypeAvailability>> availability(
    DateTime startsAt,
    DateTime endsAt,
  );

  /// Lưới tồn phòng theo block 30 phút, tối đa 7 ngày mỗi lần (`GET /bookings/inventory`).
  Future<List<RoomTypeInventory>> inventory(DateTime startsAt, DateTime endsAt);

  /// Giữ chỗ một phòng cho đơn nhập tay (`POST /bookings`), hết hạn sau 10 phút
  /// nếu không xác nhận. Gửi lại sẽ tạo giữ chỗ thứ hai: máy chủ không chống trùng.
  /// Giữ chỗ một đơn, mỗi phần tử [roomTypeIds] là một phòng (lặp hạng để giữ nhiều
  /// phòng cùng hạng). Mọi phòng chung loại khách và khung giờ.
  Future<HeldBooking> hold({
    required String channelCode,
    required List<String> roomTypeIds,
    required StayType stayType,
    required DateTime startsAt,
    required DateTime endsAt,
    String? nickname,
  });

  Future<void> walkIn({
    required String roomId,
    required StayType stayType,
    required DateTime endsAt,
    String? nickname,
  });

  /// "Nhận đơn". Người khác đã nhận trước thì vẫn thành công.
  Future<void> acknowledge(String bookingId);
  Future<void> confirm(String bookingId, {String? externalCode});

  /// Bổ sung mã đơn của kênh cho đơn đã xác nhận mà chưa có mã. Máy chủ không sửa
  /// mã đã có.
  Future<void> addExternalCode(String bookingId, String externalCode);

  /// Đánh dấu hoặc bỏ đánh dấu đơn không hoàn tiền (chủ, quản lý). Gửi lại đúng giá
  /// trị đang có thì máy chủ không đổi gì, nên gửi lại sau lỗi mạng là an toàn.
  /// [confirmEndedPeriod]: người dùng đã đọc cảnh báo kỳ đối soát của đơn đã qua
  /// (máy chủ trả 409 `settlement_period_ended` khi chưa có).
  Future<void> setNonRefundable(
    String bookingId,
    bool nonRefundable, {
    bool confirmEndedPeriod = false,
  });

  /// Huỷ đơn. [by] `null` là không hỏi bên huỷ, máy chủ ghi là chưa biết.
  Future<void> cancel(
    String bookingId, {
    CancelledBy? by,
    bool confirmEndedPeriod = false,
  });

  /// Sửa bên huỷ của đơn đã huỷ. [confirmEndedPeriod] như [setNonRefundable].
  Future<void> setCancelledBy(
    String bookingId,
    CancelledBy by, {
    bool confirmEndedPeriod = false,
  });

  /// Bỏ giữ chỗ: máy chủ chỉ huỷ đơn còn đang giữ. Trả về trạng thái sau đó.
  Future<BookingStatus> releaseHold(String bookingId);
  Future<void> assign(String stayId, String roomId);

  /// Id phòng mà khách cùng tên đang hoặc sắp ở, cho lượt chưa xếp phòng.
  /// Chỉ là gợi ý, lễ tân quyết định.
  Future<List<String>> suggestedRoomIds(String stayId);
  Future<void> checkIn(String stayId, String roomId);

  /// Trả phòng. `true`: khách trả muộn mà giờ dọn vướng khách kế tiếp hoặc hạng đã kín, máy
  /// chủ vẫn trả phòng, quầy phải dọn gấp (câu 103: A). Dọn 0 phút thì luôn `false`. Gửi lại
  /// thì máy chủ báo lại dọn gấp chỉ khi phòng vẫn chưa bấm "Đã dọn xong".
  Future<bool> checkOut(String stayId);

  /// "Đã dọn xong" cho lượt vừa trả [stayId] của phòng [roomId] (câu 101: A). Quầy khác đã
  /// bấm thì vẫn thành công; phòng vừa có lượt trả khác thì máy chủ trả 409.
  Future<void> markCleaned(String roomId, String stayId);
  Future<void> move(String stayId, String roomId);
  Future<void> extend(String stayId, DateTime endsAt);
  Future<void> markNoShow(String stayId);

  /// Sửa giờ vào/ra dự kiến của lượt đã chốt (`POST /booking-rooms/:id/amend`),
  /// bắt buộc lý do, máy chủ ghi nhật ký. Gửi ít nhất một giờ; gửi lại đúng giờ
  /// đang có thì máy chủ không đổi gì, nên gửi lại sau lỗi mạng là an toàn.
  Future<void> amend(
    String stayId, {
    required String reason,
    DateTime? startsAt,
    DateTime? endsAt,
    bool confirmEndedPeriod = false,
  });

  /// "Khách đã ở xong" (`POST /booking-rooms/:id/stayed`): lượt quá giờ ra mà quầy quên
  /// nhận phòng. Giờ vào/ra máy chủ lấy theo đơn. Gửi lại cùng phòng sau lỗi mạng thì máy
  /// chủ coi là xong, không ghi thêm.
  Future<void> completeStay(
    String stayId, {
    required String roomId,
    required String reason,
    bool confirmEndedPeriod = false,
  });
}

class HttpFrontDeskApi implements FrontDeskApi {
  HttpFrontDeskApi(this.client);

  final ApiClient client;

  static const _pageSize = 200;

  /// Chặn vòng lặp vô tận; 2000 đơn là quá xa nhu cầu một quầy.
  static const _maxPages = 10;

  /// Máy chủ đòi giờ kèm múi giờ.
  static String _instant(DateTime t) => hotelInstant(t);

  static String? _optionalInstant(DateTime? t) =>
      t == null ? null : _instant(t);

  static List<Map<String, Object?>> _list(Object? data) =>
      (data as List<Object?>).cast<Map<String, Object?>>();

  @override
  Future<List<Room>> rooms() async =>
      _list(await client.get('rooms')).map(Room.fromJson).toList();

  @override
  Future<List<Booking>> bookings(DateTime from, DateTime to) async {
    final pages = await Future.wait([
      _allPages({'from': _instant(from), 'to': _instant(to)}),
      // Khách quên trả phòng hay không đến từ hôm trước vẫn phải thấy để chốt.
      _allPages({'unsettled': 'true'}),
      // Đơn phải reo dù ngày đến nằm ngoài khoảng đang xem.
      _allPages({'awaitingAck': 'true'}),
    ]);
    final byId = {
      for (final booking in pages.expand((p) => p)) booking.id: booking,
    };
    return byId.values.toList();
  }

  @override
  Future<Booking> bookingById(String bookingId) async => Booking.fromJson(
    await client.get('bookings/${Uri.encodeComponent(bookingId)}')
        as Map<String, Object?>,
  );

  @override
  Future<List<SaleChannel>> channels() async =>
      _list(await client.get('channels')).map(SaleChannel.fromJson).toList();

  @override
  Future<bool> backupAlertsPaused() async =>
      (await client.get('hotel/alert-settings')
              as Map<String, Object?>)['limitReached']
          as bool;

  Future<List<Booking>> _allPages(Map<String, String> filter) async {
    final all = <Booking>[];
    for (var page = 0; page < _maxPages; page++) {
      final rows = _list(
        await client.get('bookings', {
          ...filter,
          'limit': '$_pageSize',
          if (all.isNotEmpty) 'after': all.last.id,
        }),
      );
      all.addAll(rows.map(Booking.fromJson));
      if (rows.length < _pageSize) break;
    }
    return all;
  }

  @override
  Future<List<RoomTypeAvailability>> availability(
    DateTime startsAt,
    DateTime endsAt,
  ) async => _list(
    await client.get('bookings/availability', {
      'startsAt': _instant(startsAt),
      'endsAt': _instant(endsAt),
    }),
  ).map(RoomTypeAvailability.fromJson).toList();

  @override
  Future<List<RoomTypeInventory>> inventory(
    DateTime startsAt,
    DateTime endsAt,
  ) async => _list(
    await client.get('bookings/inventory', {
      'startsAt': _instant(startsAt),
      'endsAt': _instant(endsAt),
    }),
  ).map(RoomTypeInventory.fromJson).toList();

  @override
  Future<HeldBooking> hold({
    required String channelCode,
    required List<String> roomTypeIds,
    required StayType stayType,
    required DateTime startsAt,
    required DateTime endsAt,
    String? nickname,
  }) async => HeldBooking.fromJson(
    await client.post('bookings', {
      'channelCode': channelCode,
      'guestNickname': ?nickname,
      'rooms': [
        for (final roomTypeId in roomTypeIds)
          {
            'roomTypeId': roomTypeId,
            'stayType': stayType.wire,
            'startsAt': _instant(startsAt),
            'endsAt': _instant(endsAt),
          },
      ],
    }) as Map<String, Object?>,
  );

  @override
  Future<void> walkIn({
    required String roomId,
    required StayType stayType,
    required DateTime endsAt,
    String? nickname,
  }) => client.post('bookings/walk-in', {
    'roomId': roomId,
    'stayType': stayType.wire,
    'endsAt': _instant(endsAt),
    'guestNickname': ?nickname,
  });

  @override
  Future<void> acknowledge(String bookingId) =>
      client.post('bookings/$bookingId/acknowledge');

  @override
  Future<void> confirm(String bookingId, {String? externalCode}) => client.post(
    'bookings/$bookingId/confirm',
    {'externalCode': ?externalCode},
  );

  @override
  Future<void> addExternalCode(String bookingId, String externalCode) => client
      .put('bookings/$bookingId/external-code', {'externalCode': externalCode});

  @override
  Future<void> setNonRefundable(
    String bookingId,
    bool nonRefundable, {
    bool confirmEndedPeriod = false,
  }) => client.put('bookings/$bookingId/non-refundable', {
    'nonRefundable': nonRefundable,
    if (confirmEndedPeriod) 'confirmEndedPeriod': true,
  });

  @override
  Future<void> cancel(
    String bookingId, {
    CancelledBy? by,
    bool confirmEndedPeriod = false,
  }) => client.post(
    'bookings/$bookingId/cancel',
    by == null
        ? null
        : {
            'cancelledBy': by.name,
            if (confirmEndedPeriod) 'confirmEndedPeriod': true,
          },
  );

  @override
  Future<void> setCancelledBy(
    String bookingId,
    CancelledBy by, {
    bool confirmEndedPeriod = false,
  }) => client.put('bookings/$bookingId/cancelled-by', {
    'cancelledBy': by.name,
    if (confirmEndedPeriod) 'confirmEndedPeriod': true,
  });

  @override
  Future<BookingStatus> releaseHold(String bookingId) async {
    final data = await client.post('bookings/$bookingId/release-hold');
    return BookingStatus.values.byName(
      (data as Map<String, Object?>)['status'] as String,
    );
  }

  @override
  Future<void> assign(String stayId, String roomId) =>
      client.post('booking-rooms/$stayId/assign', {'roomId': roomId});

  /// Chỉ là gợi ý: dữ liệu lạ thì bỏ dòng đó (hoặc cả danh sách), không báo lỗi.
  @override
  Future<List<String>> suggestedRoomIds(String stayId) async {
    final data = await client.get('booking-rooms/$stayId/room-suggestions');
    if (data is! List<Object?>) return const [];
    return [
      for (final row in data)
        if (row case {'roomId': final String id}) id,
    ];
  }

  @override
  Future<void> checkIn(String stayId, String roomId) =>
      client.post('booking-rooms/$stayId/check-in', {'roomId': roomId});

  @override
  Future<bool> checkOut(String stayId) async =>
      switch (await client.post('booking-rooms/$stayId/check-out')) {
        {'cleaningRush': final bool rush} => rush,
        // Máy chủ cũ chưa báo dọn gấp.
        _ => false,
      };

  @override
  Future<void> markCleaned(String roomId, String stayId) =>
      client.post('rooms/$roomId/cleaned', {'bookingRoomId': stayId});

  @override
  Future<void> move(String stayId, String roomId) =>
      client.post('booking-rooms/$stayId/move', {'roomId': roomId});

  @override
  Future<void> extend(String stayId, DateTime endsAt) =>
      client.post('booking-rooms/$stayId/extend', {'endsAt': _instant(endsAt)});

  @override
  Future<void> markNoShow(String stayId) =>
      client.post('booking-rooms/$stayId/no-show');

  /// Backend dùng strictObject: giờ không đổi thì không gửi khoá đó.
  @override
  Future<void> amend(
    String stayId, {
    required String reason,
    DateTime? startsAt,
    DateTime? endsAt,
    bool confirmEndedPeriod = false,
  }) => client.post('booking-rooms/$stayId/amend', {
    'reason': reason,
    'startsAt': ?_optionalInstant(startsAt),
    'endsAt': ?_optionalInstant(endsAt),
    if (confirmEndedPeriod) 'confirmEndedPeriod': true,
  });

  @override
  Future<void> completeStay(
    String stayId, {
    required String roomId,
    required String reason,
    bool confirmEndedPeriod = false,
  }) => client.post('booking-rooms/$stayId/stayed', {
    'roomId': roomId,
    'reason': reason,
    if (confirmEndedPeriod) 'confirmEndedPeriod': true,
  });
}
