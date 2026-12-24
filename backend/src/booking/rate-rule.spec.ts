import { effectiveRate, type RateRule } from './rate-rule.js';
import type { RoomRate } from './room-rate.js';

const ZONE = 'Asia/Ho_Chi_Minh';
const price = (hourFirstVnd: number): RoomRate => ({
  hourFirstHours: 2,
  hourFirstVnd,
  hourExtraVnd: 40_000,
  nightVnd: 300_000,
  dayVnd: 450_000,
});
const BASE = price(1);
const rule = (vnd: number, when: Partial<RateRule>): RateRule => ({
  dateFrom: null,
  dateTo: null,
  weekdays: null,
  timeFrom: null,
  timeTo: null,
  rate: price(vnd),
  ...when,
});
/** Giờ Việt Nam. 2027-01-09 là thứ Bảy. */
const pick = (rules: RateRule[], at: string, zone = ZONE) =>
  effectiveRate(BASE, rules, new Date(`${at}:00+07:00`), zone)?.hourFirstVnd;

const SAT = 6;
const evening = { timeFrom: '18:00', timeTo: '22:00' };
const overnight = { timeFrom: '22:00', timeTo: '06:00' };

describe('effectiveRate', () => {
  it('không có luật hoặc không luật nào khớp thì giá thường', () => {
    expect(pick([], '2027-01-09T14:00')).toBe(1);
    expect(pick([rule(2, { weekdays: [7] })], '2027-01-09T14:00')).toBe(1);
  });

  it('hạng chưa có giá thường thì vẫn null dù có luật khớp', () => {
    const at = new Date('2027-01-09T14:00:00+07:00');
    expect(
      effectiveRate(null, [rule(2, { weekdays: [SAT] })], at, ZONE),
    ).toBeNull();
  });

  it.each([
    ['17:00', 1],
    ['17:59', 1],
    ['18:00', 2],
    ['21:59', 2],
    ['22:00', 1],
  ])('khung 18:00-22:00, nhận phòng %s', (time, expected) => {
    expect(pick([rule(2, evening)], `2027-01-09T${time}`)).toBe(expected);
  });

  it.each([
    ['2027-01-09T21:59', 1],
    ['2027-01-09T22:00', 2],
    ['2027-01-09T23:59', 2],
    ['2027-01-10T00:00', 2],
    ['2027-01-10T02:00', 2],
    ['2027-01-10T05:59', 2],
    ['2027-01-10T06:00', 1],
    // Sáng thứ Bảy thuộc khung bắt đầu từ thứ Sáu; tối Chủ nhật là khung của Chủ nhật.
    ['2027-01-09T02:00', 1],
    ['2027-01-10T22:00', 1],
  ])('thứ Bảy 22:00-06:00, nhận phòng %s', (at, expected) => {
    expect(pick([rule(2, { weekdays: [SAT], ...overnight })], at)).toBe(
      expected,
    );
  });

  it('khung tới 00:00 không lấn sang hôm sau', () => {
    const rules = [
      rule(2, { weekdays: [SAT], timeFrom: '18:00', timeTo: '00:00' }),
    ];
    expect(pick(rules, '2027-01-09T23:59')).toBe(2);
    expect(pick(rules, '2027-01-10T00:00')).toBe(1);
  });

  it.each([
    ['2026-12-30T23:59', 1],
    ['2026-12-31T00:00', 2],
    ['2027-01-01T23:59', 2],
    ['2027-01-02T00:00', 1],
  ])('ngày cụ thể tính cả hai đầu: %s', (at, expected) => {
    const rules = [rule(2, { dateFrom: '2026-12-31', dateTo: '2027-01-01' })];
    expect(pick(rules, at)).toBe(expected);
  });

  it('ngày cụ thể có khung qua nửa đêm xét theo ngày bắt đầu, qua cả năm mới', () => {
    const rules = [
      rule(2, { dateFrom: '2026-12-31', dateTo: '2026-12-31', ...overnight }),
    ];
    expect(pick(rules, '2027-01-01T02:00')).toBe(2);
    expect(pick(rules, '2026-12-31T02:00')).toBe(1);
    expect(pick(rules, '2027-01-01T22:00')).toBe(1);
  });

  it('có cả ngày và thứ thì phải khớp cả hai', () => {
    const rules = [
      rule(2, {
        dateFrom: '2027-01-01',
        dateTo: '2027-01-31',
        weekdays: [SAT],
      }),
    ];
    expect(pick(rules, '2027-01-09T14:00')).toBe(2);
    expect(pick(rules, '2027-01-08T14:00')).toBe(1);
    expect(pick(rules, '2027-02-06T14:00')).toBe(1);
  });

  it('Chủ nhật là 7, Thứ Hai là 1', () => {
    expect(pick([rule(2, { weekdays: [7] })], '2027-01-10T14:00')).toBe(2);
    expect(pick([rule(2, { weekdays: [1] })], '2027-01-11T14:00')).toBe(2);
  });

  it('lễ trùng thứ Bảy: giá lễ thắng, kể cả khi giá thứ Bảy có khung giờ và tạo sau', () => {
    const holiday = rule(2, { dateFrom: '2027-01-09', dateTo: '2027-01-09' });
    const saturday = rule(3, { weekdays: [SAT], ...evening });
    expect(pick([holiday, saturday], '2027-01-09T19:00')).toBe(2);
    expect(pick([saturday, holiday], '2027-01-09T19:00')).toBe(2);
    // Thứ Bảy tuần sau không phải lễ.
    expect(pick([holiday, saturday], '2027-01-16T19:00')).toBe(3);
  });

  it('cùng nhóm: có khung giờ thắng không có, khung ngắn hơn thắng', () => {
    const allDay = rule(2, { weekdays: [SAT] });
    const long = rule(3, { timeFrom: '12:00', timeTo: '23:00' });
    const short = rule(4, evening);
    for (const rules of [
      [allDay, long, short],
      [short, long, allDay],
    ]) {
      expect(pick(rules, '2027-01-09T19:00')).toBe(4);
      expect(pick(rules, '2027-01-09T13:00')).toBe(3);
      expect(pick(rules, '2027-01-09T10:00')).toBe(2);
    }
  });

  it('độ dài khung qua nửa đêm tính đúng, không âm', () => {
    const night = rule(2, overnight); // 8 giờ
    const short = rule(3, { timeFrom: '20:00', timeTo: '23:00' });
    expect(pick([night, short], '2027-01-09T22:30')).toBe(3);
    expect(pick([short, night], '2027-01-09T22:30')).toBe(3);
  });

  it('còn hoà thì luật tạo sau (đứng sau) thắng', () => {
    const a = rule(2, { weekdays: [SAT] });
    const b = rule(3, { weekdays: [SAT, 7] });
    expect(pick([a, b], '2027-01-09T14:00')).toBe(3);
    expect(pick([b, a], '2027-01-09T14:00')).toBe(2);
  });

  it('dùng giờ của khách sạn, không phải giờ máy chủ', () => {
    // 01:00 Chủ nhật ở Việt Nam là 03:00 Chủ nhật ở Tokyo, 18:00 thứ Bảy ở UTC.
    const rules = [rule(2, { weekdays: [SAT] })];
    expect(pick(rules, '2027-01-10T01:00')).toBe(1);
    expect(pick(rules, '2027-01-10T01:00', 'UTC')).toBe(2);
  });
});
