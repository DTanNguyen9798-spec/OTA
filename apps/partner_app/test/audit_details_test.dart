import 'package:flutter_test/flutter_test.dart';
import 'package:partner_app/data/staff_api.dart';
import 'package:partner_app/ui/audit_details.dart';

const a = '11111111-1111-4111-8111-111111111111';
const b = '22222222-2222-4222-8222-222222222222';
const c = '33333333-3333-4333-8333-333333333333';

String details(
  String action, {
  String? type,
  String? id,
  Map<String, Object?> details = const {},
  Map<String, String> labels = const {},
}) => auditDetails(
  AuditRecord(
    id: '1',
    at: DateTime.utc(2026, 12, 27, 20),
    action: action,
    targetType: type,
    targetId: id,
    details: details,
    labels: labels,
  ),
);

void main() {
  test('đơn hiện mã đơn, tiền và giá trị cũ mới dễ đọc', () {
    expect(
      details(
        'booking.price_updated',
        type: 'booking',
        id: a,
        labels: {a: 'MAU-12'},
        details: {
          'listPriceVndFrom': 300000,
          'listPriceVndTo': 350000,
          'hotelDiscountVndFrom': null,
          'hotelDiscountVndTo': 0,
          'channelDiscountVndFrom': null,
          'channelDiscountVndTo': null,
          'endedPeriodFrom': '2026-12-01',
          'endedPeriodTo': '2026-12-15',
        },
      ),
      'Đơn MAU-12 · Giá: 300.000 đ → 350.000 đ · '
      'Khách sạn giảm: trống → 0 đ · Kỳ đối soát: 01/12/2026 – 15/12/2026',
    );
  });

  test('chuyển phòng, sửa giờ: tên phòng và giờ khách sạn, ẩn mã nội bộ', () {
    expect(
      details(
        'booking.guest_moved',
        type: 'booking',
        id: a,
        labels: {a: 'MAU-12', b: '101', c: '202'},
        details: {
          'fromRoomId': b,
          'toRoomId': c,
          'fromBookingRoomId': b,
          'toBookingRoomId': c,
        },
      ),
      'Đơn MAU-12 · Phòng: 101 → 202',
    );
    expect(
      details(
        'booking.extended',
        type: 'booking',
        id: a,
        labels: {a: 'MAU-12', b: 'MAU-12'},
        details: {
          'bookingRoomId': b,
          'fromEndsAt': '2026-12-27T14:00:00.000Z',
          'toEndsAt': '2026-12-27T18:30:00.000Z',
        },
      ),
      'Đơn MAU-12 · Giờ ra: 21:00 → 01:30 28/12',
    );
  });

  test('from, to không kèm tên hiểu theo thao tác', () {
    expect(
      details(
        'booking.cancelled_by_updated',
        details: {'from': 'hotel', 'to': 'guest'},
      ),
      'Bên huỷ: Khách sạn → Khách',
    );
    expect(
      details(
        'booking.non_refundable_updated',
        details: {'from': false, 'to': true, 'status': 'confirmed'},
      ),
      'Không hoàn tiền: không → có · Trạng thái: Đã xác nhận',
    );
    expect(
      details(
        'settlement.unlocked',
        type: 'settlement_lock',
        id: a,
        details: {
          'channel': 'g2j',
          'from': '2026-12-01',
          'to': '2026-12-15',
          'reason': 'Kênh báo sai số',
        },
      ),
      'Kênh: g2j · Kỳ: 01/12/2026 – 15/12/2026 · Lý do: Kênh báo sai số',
    );
  });

  test('đơn app Khách, khách tại quầy hiện tên kênh thay cho mã', () {
    String held(String channel) => details(
      'booking.held',
      type: 'booking',
      id: a,
      details: {'channel': channel},
    );
    expect(held('direct'), contains('Kênh: Đặt trực tiếp trên app/web'));
    expect(held('walk_in'), contains('Kênh: Tại quầy'));
    expect(held('other'), contains('Kênh: Khác'));
  });

  test('thêm và xoá giá riêng chỉ hiện một phía', () {
    const values = {'timeFrom': '22:00', 'timeTo': '06:00', 'weekdays': '6,7'};
    const text = 'Từ giờ: 22:00 · Đến giờ: 06:00 · Thứ: T7, CN';
    expect(
      details(
        'hotel.rate_rule_created',
        details: {
          for (final e in values.entries) ...{
            '${e.key}From': null,
            '${e.key}To': e.value,
          },
        },
      ),
      text,
    );
    expect(
      details(
        'hotel.rate_rule_deleted',
        details: {
          for (final e in values.entries) ...{
            '${e.key}From': e.value,
            '${e.key}To': null,
          },
        },
      ),
      text,
    );
  });

  test('hồ sơ lưu trú đã xoá vẫn hiện mã đơn', () {
    expect(
      details(
        'stay_guest.deleted',
        type: 'stay_guest',
        id: a,
        labels: {b: 'MAU-7'},
        details: {'bookingRoomId': b},
      ),
      'Đơn MAU-7',
    );
  });

  test('mã phòng không lặp, phòng cũ hiện riêng khi thiếu đầu kia', () {
    expect(
      details(
        'room.locked',
        type: 'room',
        id: a,
        labels: {a: '101', b: 'Standard'},
        details: {'roomCode': '101', 'roomTypeId': b},
      ),
      'Phòng 101 · Hạng: Standard',
    );
    expect(
      details(
        'booking.stay_completed',
        labels: {b: '101', c: '202'},
        details: {'roomId': c, 'fromRoomId': b},
      ),
      'Phòng cũ: 101 · Phòng: 202',
    );
  });

  test('máy chủ cũ không trả labels: giấu UUID, trường lạ hiện nguyên', () {
    expect(
      details(
        'booking.checked_in',
        type: 'booking',
        id: a,
        details: {'roomId': b, 'fromStatus': 'no_show', 'truongMoi': 'x'},
      ),
      'Trạng thái cũ: Không đến · truongMoi: x',
    );
    expect(
      AuditRecord.fromJson(const {
        'id': 1,
        'at': '2026-12-15T02:00:00.000Z',
        'action': 'auth.login',
      }).labels,
      isEmpty,
    );
  });
}
