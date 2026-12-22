import { isGuestWindow } from './guest-window.js';
import type { StayType } from './booking.service.js';
import {
  type BookingRules,
  DEFAULT_BOOKING_RULES,
} from '../hotel/booking-rules.js';

const ZONE = 'Asia/Ho_Chi_Minh';
const at = (time: string) => new Date(`2027-01-${time}:00+07:00`);
const check = (
  type: StayType,
  from: string,
  to: string,
  now = '10T09:00',
  rules: BookingRules = DEFAULT_BOOKING_RULES,
) => isGuestWindow(type, at(from), at(to), at(now), ZONE, rules);

describe('khung giờ khách tự đặt', () => {
  it('theo giờ: bước 30 phút, trọn giờ, từ 1 đến 8 tiếng', () => {
    expect(check('hour', '10T14:30', '10T16:30')).toBe(true);
    expect(check('hour', '10T23:00', '11T07:00')).toBe(true);
    expect(check('hour', '10T14:00', '10T23:00')).toBe(false);
    expect(check('hour', '10T14:15', '10T16:15')).toBe(false);
    expect(check('hour', '10T14:00', '10T15:30')).toBe(false);
    expect(check('hour', '10T14:00', '10T14:00')).toBe(false);
  });

  it('không đặt giờ đã qua, chỉ bù 5 phút trễ mạng', () => {
    expect(check('hour', '10T09:00', '10T10:00', '10T09:05')).toBe(true);
    expect(check('hour', '10T09:00', '10T10:00', '10T09:06')).toBe(false);
  });

  it('đặt trước 3 ngày, tính cả hôm nay', () => {
    expect(check('hour', '12T23:00', '13T00:00')).toBe(true);
    expect(check('hour', '13T00:00', '13T01:00')).toBe(false);
  });

  it('qua đêm: vào từ 22:00 tới 03:00, ra đúng 12:00', () => {
    expect(check('night', '10T22:00', '11T12:00')).toBe(true);
    expect(check('night', '11T03:00', '11T12:00')).toBe(true);
    // Đêm hôm qua vẫn đặt được sau nửa đêm.
    expect(check('night', '10T01:30', '10T12:00', '10T01:10')).toBe(true);
    expect(check('night', '10T21:30', '11T12:00')).toBe(false);
    expect(check('night', '11T03:30', '11T12:00')).toBe(false);
    expect(check('night', '10T22:00', '11T11:00')).toBe(false);
    expect(check('night', '10T22:00', '12T12:00')).toBe(false);
  });

  it('theo ngày: vào từ 14:00 tới 03:00, ra 12:00 hôm sau', () => {
    expect(check('day', '10T14:00', '11T12:00')).toBe(true);
    expect(check('day', '11T03:00', '11T12:00')).toBe(true);
    expect(check('day', '10T13:30', '11T12:00')).toBe(false);
    expect(check('day', '10T14:00', '12T12:00')).toBe(false);
  });

  it('tính theo giờ của khách sạn, không theo cách ghi múi giờ', () => {
    expect(
      isGuestWindow(
        'night',
        new Date('2027-01-10T15:00:00Z'),
        new Date('2027-01-11T05:00:00Z'),
        at('10T09:00'),
        ZONE,
        DEFAULT_BOOKING_RULES,
      ),
    ).toBe(true);
  });

  describe('theo quy tắc riêng của khách sạn', () => {
    const rules = (custom: Partial<BookingRules>) => ({
      ...DEFAULT_BOOKING_RULES,
      ...custom,
    });

    it('theo giờ: tối đa theo maxHours', () => {
      const twelve = rules({ maxHours: 12 });
      expect(check('hour', '10T10:00', '10T22:00', '10T09:00', twelve)).toBe(
        true,
      );
      expect(check('hour', '10T10:00', '10T23:00', '10T09:00', twelve)).toBe(
        false,
      );
      const one = rules({ maxHours: 1 });
      expect(check('hour', '10T10:00', '10T11:00', '10T09:00', one)).toBe(true);
      expect(check('hour', '10T10:00', '10T12:00', '10T09:00', one)).toBe(
        false,
      );
    });

    it('đặt trước theo bookableDays, tính cả hôm nay', () => {
      const week = rules({ bookableDays: 7 });
      expect(check('hour', '16T23:00', '17T00:00', '10T09:00', week)).toBe(
        true,
      );
      expect(check('hour', '17T00:00', '17T01:00', '10T09:00', week)).toBe(
        false,
      );
      const today = rules({ bookableDays: 1 });
      expect(check('hour', '10T23:00', '11T00:00', '10T09:00', today)).toBe(
        true,
      );
      expect(check('hour', '11T00:00', '11T01:00', '10T09:00', today)).toBe(
        false,
      );
    });

    it('đặt trước 1 ngày: vào sau nửa đêm vẫn thuộc đêm nay', () => {
      const today = rules({ bookableDays: 1 });
      for (const type of ['night', 'day'] as const) {
        const late = (from: string, to: string) =>
          check(type, from, to, '10T23:40', today);
        expect(late('11T00:00', '11T12:00')).toBe(true);
        expect(late('11T03:00', '11T12:00')).toBe(true);
        expect(late('11T03:30', '11T12:00')).toBe(false);
        // Đêm và ngày mai vẫn ngoài hạn.
        expect(late('11T14:00', '12T12:00')).toBe(false);
        expect(late('11T22:00', '12T12:00')).toBe(false);
        expect(late('12T00:00', '12T12:00')).toBe(false);
      }
      // Theo giờ vẫn tính theo ngày của giờ vào.
      expect(check('hour', '11T00:00', '11T02:00', '10T23:40', today)).toBe(
        false,
      );
    });

    it('đặt trước 3 ngày: đêm cuối nhận tới 03:00, đêm kế tiếp thì không', () => {
      for (const type of ['night', 'day'] as const) {
        expect(check(type, '13T00:00', '13T12:00')).toBe(true);
        expect(check(type, '13T03:00', '13T12:00')).toBe(true);
        expect(check(type, '13T22:00', '14T12:00')).toBe(false);
        expect(check(type, '14T00:00', '14T12:00')).toBe(false);
      }
    });

    it('theo ngày: vào trễ nhất theo dayLastStartHour', () => {
      const ten = rules({ dayLastStartHour: 22 });
      expect(check('day', '10T22:00', '11T12:00', '10T09:00', ten)).toBe(true);
      expect(check('day', '10T22:30', '11T12:00', '10T09:00', ten)).toBe(false);
      const five = rules({ dayLastStartHour: 29 });
      expect(check('day', '11T05:00', '11T12:00', '10T09:00', five)).toBe(true);
      expect(check('day', '11T05:30', '11T12:00', '10T09:00', five)).toBe(
        false,
      );
    });

    it('theo ngày: biên dayLastStartHour 14 và 35', () => {
      const earliest = rules({ dayLastStartHour: 14 });
      expect(check('day', '10T14:00', '11T12:00', '10T09:00', earliest)).toBe(
        true,
      );
      expect(check('day', '10T14:30', '11T12:00', '10T09:00', earliest)).toBe(
        false,
      );
      const latest = rules({ dayLastStartHour: 35 });
      expect(check('day', '11T11:00', '11T12:00', '10T09:00', latest)).toBe(
        true,
      );
      expect(check('day', '11T11:30', '11T12:00', '10T09:00', latest)).toBe(
        false,
      );
    });

    it('qua đêm vẫn vào trễ nhất 03:00, không theo dayLastStartHour', () => {
      for (const dayLastStartHour of [22, 29]) {
        const custom = rules({ dayLastStartHour });
        expect(check('night', '11T03:00', '11T12:00', '10T09:00', custom)).toBe(
          true,
        );
        expect(check('night', '11T03:30', '11T12:00', '10T09:00', custom)).toBe(
          false,
        );
      }
    });
  });
});
