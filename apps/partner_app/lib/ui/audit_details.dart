import '../data/guest_lookup_api.dart';
import '../data/hotel_time.dart';
import '../data/inbound_emails_api.dart';
import '../data/payment_reviews_api.dart';
import '../data/payments_api.dart';
import '../data/staff_api.dart';
import '../data/stay_guest_api.dart';
import 'format.dart';
import 'settlement_screen.dart' show formatIsoDate;

/// Đích của thao tác. Đích không có ở đây (khách sạn, két, thư...) thì tên thao tác đã đủ rõ.
const _targets = {
  'booking': 'Đơn',
  'stay_guest': 'Đơn',
  'room': 'Phòng',
  'room_type': 'Hạng',
  'staff': 'Nhân viên',
};

/// Tên trường trong chi tiết nhật ký. Trường chưa có ở đây thì hiện nguyên tên, không giấu.
const _fields = {
  'address': 'Địa chỉ',
  'ackClosed': 'Đóng dòng chờ nhận đơn',
  'again': 'Khai lại',
  'amenities': 'Tiện ích',
  'amountVnd': 'Số tiền',
  'anonymous': 'Ẩn danh',
  'areaId': 'Khu vực',
  'bookableDays': 'Đặt trước tối đa (ngày)',
  'bookingRoomId': 'Đơn',
  'cancelledBy': 'Bên huỷ',
  'cashInVnd': 'Tiền mặt thu',
  'cashOutVnd': 'Hoàn, sửa bớt bằng tiền mặt',
  'channel': 'Kênh',
  'channelCode': 'Kênh',
  'channelDiscountVnd': 'Kênh giảm',
  'channelNetVnd': 'Công nợ kênh (âm: khách sạn nợ kênh)',
  'cleaningMinutes': 'Phút dọn',
  'cleaningRush': 'Dọn gấp',
  'code': 'Mã',
  'commissionVnd': 'Hoa hồng',
  'counted': 'Số đơn tính',
  'countedCashVnd': 'Tiền đếm được',
  'dailyLimit': 'Tối đa mỗi ngày',
  'dateFrom': 'Từ ngày',
  'dateTo': 'Đến ngày',
  'dayLastStartHour': 'Giờ vào muộn nhất của ngày',
  'dayVnd': 'Giá ngày',
  'description': 'Mô tả',
  'differenceVnd': 'Chênh lệch',
  'displayNameChanged': 'Đổi tên hiển thị',
  'enabled': 'Bật',
  'endedPeriod': 'Kỳ đối soát',
  'expectedCashVnd': 'Tiền phải có',
  'expectedVnd': 'Phải nhận',
  'expenseCount': 'Số khoản chi',
  'expensesVnd': 'Tổng chi',
  'fields': 'Trường đã sửa',
  'hasExternalCode': 'Có mã đơn của kênh',
  'hotelDiscountVnd': 'Khách sạn giảm',
  'hourExtraVnd': 'Giá mỗi giờ thêm',
  'hourFirstHours': 'Số giờ đầu',
  'hourFirstVnd': 'Giá giờ đầu',
  'isActive': 'Đang dùng',
  'kind': 'Loại',
  'kinds': 'Tra theo',
  'label': 'Nhãn',
  'listPriceVnd': 'Giá',
  'lockedAt': 'Khoá từ',
  'maxHours': 'Số giờ tối đa',
  'method': 'Cách trả',
  'missingFields': 'Số trường còn thiếu',
  'missingTerms': 'Đơn thiếu điều khoản',
  'movedToPeriod': 'Chuyển sang kỳ',
  'name': 'Tên',
  'needsReview': 'Đơn cần xem',
  'nightVnd': 'Giá đêm',
  'openingCashVnd': 'Tiền đầu ca',
  'outcome': 'Kết quả',
  'overdue': 'Trả quá giờ',
  'past': 'Khách đã trả phòng',
  'permission': 'Quyền',
  'permissionsRevoked': 'Quyền bị thu',
  'previousStatus': 'Trước đó',
  'reason': 'Lý do',
  'receivedVnd': 'Thực nhận',
  'results': 'Số kết quả',
  'reviewStatus': 'Duyệt',
  'revoked': 'Số máy',
  'role': 'Vai trò',
  'roomCode': 'Mã phòng',
  'roomId': 'Phòng',
  'roomTypeCode': 'Mã hạng',
  'roomTypeId': 'Hạng',
  'rooms': 'Số phòng',
  'rush': 'Dọn gấp',
  'source': 'Nguồn',
  'hotelCodeAssigned': 'Mã khách sạn',
  'startsAt': 'Giờ vào',
  'endsAt': 'Giờ ra',
  'status': 'Trạng thái',
  'stayType': 'Loại lượt ở',
  'threshold': 'Ngưỡng',
  'timeFrom': 'Từ giờ',
  'timeTo': 'Đến giờ',
  'truncated': 'Còn kết quả khác',
  'vacatedAt': 'Khách trả lúc',
  'via': 'Bằng cách',
  'waitedSeconds': 'Chờ (giây)',
  'weekdays': 'Thứ',
};

/// Mã nội bộ không tra ra được gì trong app.
const _hidden = {
  'paymentId',
  'correctsId',
  'correctionId',
  'requestId',
  'expenseId',
  'fromBookingRoomId',
  'toBookingRoomId',
};

const _status = {
  'held': 'Đang giữ chỗ',
  'confirmed': 'Đã xác nhận',
  'expired': 'Hết hạn giữ chỗ',
  'reserved': 'Chưa nhận phòng',
  'checked_in': 'Đang ở',
  'checked_out': 'Đã trả phòng',
  'cancelled': 'Đã huỷ',
  'no_show': 'Không đến',
};

/// Các kênh có sẵn mà mã không tự đọc được; kênh khác thì mã đã gần giống tên.
const _channels = {
  'direct': 'Đặt trực tiếp trên app/web',
  'walk_in': 'Tại quầy',
  'other': 'Khác',
};

const _party = {'guest': 'Khách', 'hotel': 'Khách sạn'};

/// Nghĩa của mã trong từng trường. Mã lạ hiện nguyên.
final Map<String, Map<String, String>> _values = {
  'by': _party,
  'source': const {'server_command': 'Lệnh trên máy chủ'},
  'cancelledBy': _party,
  'channel': _channels,
  'channelCode': _channels,
  'status': _status,
  'kind': paymentKindLabels,
  'method': paymentMethodLabels,
  'outcome': reviewOutcomeLabels,
  'reviewStatus': reviewStatusLabels,
  'previousStatus': reviewStatusLabels,
  'reason': inboundEmailReasonLabels,
  'kinds': guestLookupKindLabels,
  'fields': stayGuestFieldLabels,
  'permission': {for (final p in staffPermissions) p: permissionLabel(p)},
  'permissionsRevoked': {
    for (final p in staffPermissions) p: permissionLabel(p),
  },
  'role': {for (final r in staffRoles) r: roleLabel(r)},
  'stayType': const {
    'hour': 'Theo giờ',
    'night': 'Qua đêm',
    'day': 'Theo ngày',
  },
  'via': const {
    'button': 'Bấm Nhận đơn',
    'room_assigned': 'Xếp phòng',
    'checked_in': 'Nhận phòng',
    'no_show': 'Ghi không đến',
  },
  'weekdays': const {
    '1': 'T2',
    '2': 'T3',
    '3': 'T4',
    '4': 'T5',
    '5': 'T6',
    '6': 'T7',
    '7': 'CN',
  },
};

/// Trường ghép nhiều mã bằng dấu phẩy.
const _lists = {'fields', 'kinds', 'permissionsRevoked', 'weekdays'};

/// Cặp "từ – đến" của một khoảng, không phải giá trị cũ và mới.
const _periods = {'endedPeriod', 'movedToPeriod', 'period'};

final _uuid = RegExp(
  r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
  caseSensitive: false,
);
final _instant = RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d.*Z$');
final _date = RegExp(r'^\d{4}-\d\d-\d\d$');

/// Tách `giaFrom`/`giaTo` hoặc `fromGia`/`toGia` thành tên trường và đầu nào của thay đổi.
(String, String)? _side(String key) {
  for (final (suffix, prefix) in const [('From', 'from'), ('To', 'to')]) {
    if (key.length > suffix.length && key.endsWith(suffix)) {
      return (key.substring(0, key.length - suffix.length), prefix);
    }
    if (key.length > prefix.length &&
        key.startsWith(prefix) &&
        key[prefix.length] == key[prefix.length].toUpperCase()) {
      final rest = key.substring(prefix.length);
      return (rest[0].toLowerCase() + rest.substring(1), prefix);
    }
  }
  return null;
}

/// null: không có gì đáng hiện (id không tra được tên).
String? _value(AuditRecord r, String field, Object? value) {
  if (value == null) return 'trống';
  if (value is bool) return value ? 'có' : 'không';
  if (value is int) return field.endsWith('Vnd') ? formatVnd(value) : '$value';
  final text = '$value';
  if (text.isEmpty) return 'trống';
  if (_uuid.hasMatch(text)) return r.labels[text];
  if (_instant.hasMatch(text)) return formatMoment(parseHotelTime(text), r.at);
  if (_date.hasMatch(text)) return formatIsoDate(text);
  final names = _values[field];
  if (names == null) return text;
  if (!_lists.contains(field)) return names[text] ?? text;
  return text.split(',').map((v) => names[v] ?? v).join(', ');
}

/// Dòng chi tiết dễ đọc của một nhật ký: "Đơn MAU-12 · Giá: 300.000 đ → 350.000 đ".
String auditDetails(AuditRecord r) {
  final out = <String>[];
  final target = _targets[r.targetType];
  // Hồ sơ lưu trú đã xoá thì tra đơn theo lượt ở ghi trong chi tiết.
  final targetName =
      r.labels[r.targetId] ??
      (r.targetType == 'stay_guest'
          ? r.labels[r.details['bookingRoomId']]
          : null);
  if (target != null && targetName != null) out.add('$target $targetName');

  // `from`/`to` không kèm tên: nghĩa theo thao tác.
  final bare = switch (r.action) {
    'booking.cancelled_by_updated' => 'cancelledBy',
    'booking.non_refundable_updated' => 'nonRefundable',
    _ => 'period',
  };

  final sides = <String, Map<String, Object?>>{};
  final single = <String, Object?>{};
  final order = <String>[];
  for (final MapEntry(:key, :value) in r.details.entries) {
    if (_hidden.contains(key)) continue;
    final (field, side) = switch (key) {
      'from' || 'to' => (bare, key),
      _ => _side(key) ?? (key, ''),
    };
    if (!order.contains(field)) order.add(field);
    if (side.isEmpty) {
      single[field] = value;
    } else {
      (sides[field] ??= {})[side] = value;
    }
  }

  for (final field in order) {
    if (field == 'bookingRoomId' && target == 'Đơn') continue;
    final name = switch (field) {
      'nonRefundable' => 'Không hoàn tiền',
      'period' => 'Kỳ',
      'by' => 'Người làm',
      // Mốc của số phòng mở bán, không phải giờ khách.
      'startsAt' when r.targetType == 'room_type' => 'Từ',
      'endsAt' when r.targetType == 'room_type' => 'Đến',
      _ => _fields[field] ?? field,
    };
    final pair = sides[field];
    // Cả hai đầu đều trống thì không có gì để kể.
    if (pair != null && pair.values.any((v) => v != null)) {
      final from = _value(r, field, pair['from']);
      final to = _value(r, field, pair['to']);
      if (_periods.contains(field)) {
        out.add('$name: $from – $to');
      } else if (pair.length == 1) {
        final only = pair.containsKey('from') ? from : to;
        final which = pair.containsKey('from') ? 'cũ' : 'mới';
        if (only != null) out.add('$name $which: $only');
      } else if (pair['from'] == null && r.action.endsWith('created')) {
        // Thêm mới thì chỉ có giá trị mới, xoá thì chỉ có giá trị cũ.
        if (to != null) out.add('$name: $to');
      } else if (pair['to'] == null && r.action.endsWith('deleted')) {
        if (from != null) out.add('$name: $from');
      } else if (from != null || to != null) {
        out.add('$name: ${from ?? '?'} → ${to ?? '?'}');
      }
    }
    if (single.containsKey(field)) {
      final raw = single[field];
      final text = raw == null ? null : _value(r, field, raw);
      // Mã đã nằm ở đầu dòng thì không lặp lại.
      if (text == null ||
          (field.toLowerCase().endsWith('code') && text == targetName)) {
        continue;
      }
      out.add('$name: $text');
    }
  }
  return out.join(' · ');
}
