import {
  BOOKING_RULE_LIMITS,
  BOOKING_RULES_SELECT,
  DEFAULT_BOOKING_RULES,
  type BookingRules,
} from './booking-rules.js';
import { updateBookingRulesSchema } from './booking-rules.schemas.js';

const RULES = Object.keys(BOOKING_RULE_LIMITS) as (keyof BookingRules)[];

describe('DEFAULT_BOOKING_RULES', () => {
  it('dung muc da chot', () => {
    expect(DEFAULT_BOOKING_RULES).toEqual({
      maxHours: 8,
      bookableDays: 3,
      dayLastStartHour: 27,
    });
  });

  it.each(RULES)('%s nam trong khoang hop le', (name) => {
    const { min, max } = BOOKING_RULE_LIMITS[name];
    expect(DEFAULT_BOOKING_RULES[name]).toBeGreaterThanOrEqual(min);
    expect(DEFAULT_BOOKING_RULES[name]).toBeLessThanOrEqual(max);
  });

  it('mac dinh qua duoc schema', () => {
    expect(updateBookingRulesSchema.parse(DEFAULT_BOOKING_RULES)).toEqual(
      DEFAULT_BOOKING_RULES,
    );
  });
});

describe('BOOKING_RULE_LIMITS', () => {
  it('dung khoang nhu CHECK cua database', () => {
    expect(BOOKING_RULE_LIMITS).toEqual({
      maxHours: { min: 1, max: 24 },
      bookableDays: { min: 1, max: 30 },
      dayLastStartHour: { min: 14, max: 35 },
    });
  });

  it('dayLastStartHour tu 14:00 den truoc 12:00 hom sau', () => {
    expect(BOOKING_RULE_LIMITS.dayLastStartHour.min).toBe(14);
    expect(BOOKING_RULE_LIMITS.dayLastStartHour.max).toBeLessThan(24 + 12);
  });
});

describe('BOOKING_RULES_SELECT', () => {
  it.each(RULES)('co khoa %s', (name) => {
    expect(BOOKING_RULES_SELECT).toContain(`'${name}'`);
  });

  it('doc tu bi danh h', () => {
    expect(BOOKING_RULES_SELECT).toContain('h.guest_max_hours');
    expect(BOOKING_RULES_SELECT).toContain('h.guest_bookable_days');
    expect(BOOKING_RULES_SELECT).toContain('h.guest_day_last_start_hour');
  });
});

describe('updateBookingRulesSchema', () => {
  describe.each(RULES)('%s', (name) => {
    const { min, max } = BOOKING_RULE_LIMITS[name];

    it.each([min, max, Math.floor((min + max) / 2)])('nhan %i', (value) => {
      expect(updateBookingRulesSchema.parse({ [name]: value })).toEqual({
        [name]: value,
      });
    });

    it.each([min - 1, max + 1])('tu choi %i (ngoai bien)', (value) => {
      expect(
        updateBookingRulesSchema.safeParse({ [name]: value }).success,
      ).toBe(false);
    });

    it.each([
      ['so le', min + 0.5],
      ['chuoi so', String(min)],
      ['null', null],
      ['NaN', Number.NaN],
      ['Infinity', Number.POSITIVE_INFINITY],
      ['boolean', true],
    ])('tu choi %s', (_, value) => {
      expect(
        updateBookingRulesSchema.safeParse({ [name]: value }).success,
      ).toBe(false);
    });
  });

  it('loi ngoai bien bao dung thong bao cua truong', () => {
    const result = updateBookingRulesSchema.safeParse({ maxHours: 25 });
    expect(result.success).toBe(false);
    expect(result.error?.issues[0]?.message).toBe('Số giờ tối đa từ 1 đến 24');
    expect(result.error?.issues[0]?.path).toEqual(['maxHours']);
  });

  it('nhan sua mot phan', () => {
    expect(
      updateBookingRulesSchema.parse({ bookableDays: 7, dayLastStartHour: 14 }),
    ).toEqual({ bookableDays: 7, dayLastStartHour: 14 });
  });

  it('nhan sua ca ba truong', () => {
    const all = { maxHours: 24, bookableDays: 30, dayLastStartHour: 35 };
    expect(updateBookingRulesSchema.parse(all)).toEqual(all);
  });

  it('tu choi object rong', () => {
    const result = updateBookingRulesSchema.safeParse({});
    expect(result.success).toBe(false);
    expect(result.error?.issues[0]?.message).toBe('Không có gì để sửa');
  });

  it('tu choi truong la', () => {
    expect(
      updateBookingRulesSchema.safeParse({ maxHours: 8, hotelId: 'x' }).success,
    ).toBe(false);
  });

  it.each([
    ['null', null],
    ['mang', []],
    ['chuoi', 'maxHours=8'],
    ['so', 8],
  ])('tu choi than khong phai object: %s', (_, body) => {
    expect(updateBookingRulesSchema.safeParse(body).success).toBe(false);
  });

  it.each([
    ['maxHours', 25, 'Số giờ tối đa từ 1 đến 24'],
    ['bookableDays', 0, 'Số ngày đặt trước từ 1 đến 30'],
    [
      'dayLastStartHour',
      36,
      'Giờ vào trễ nhất từ 14 (14:00) đến 35 (11:00 sáng hôm sau)',
    ],
  ])('thong bao loi giu nguyen noi dung: %s', (field, value, message) => {
    const result = updateBookingRulesSchema.safeParse({ [field]: value });
    expect(result.error?.issues[0]?.message).toBe(message);
  });
});
