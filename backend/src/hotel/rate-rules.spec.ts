import { createRateRuleSchema, updateRateRuleSchema } from './rate-rules.js';

const VALID = {
  roomTypeId: '00000000-0000-4000-8000-000000000001',
  name: 'Tối thứ Bảy',
  dateFrom: null,
  dateTo: null,
  weekdays: [6],
  timeFrom: '18:00',
  timeTo: '22:00',
  hourFirstHours: 2,
  hourFirstVnd: 200_000,
  hourExtraVnd: 60_000,
  nightVnd: 400_000,
  dayVnd: 550_000,
};
const ok = (change: object) =>
  createRateRuleSchema.safeParse({ ...VALID, ...change }).success;

describe('createRateRuleSchema', () => {
  it('nhận luật hợp lệ, gọn tên, xếp thứ tăng dần', () => {
    expect(
      createRateRuleSchema.parse({
        ...VALID,
        name: '  Tết ',
        weekdays: [7, 6],
      }),
    ).toEqual({ ...VALID, name: 'Tết', weekdays: [6, 7] });
  });

  it.each([
    ['chỉ ngày', { dateFrom: '2027-01-01', dateTo: '2027-01-01' }],
    ['chỉ thứ', { weekdays: [1, 2, 3, 4, 5, 6, 7] }],
    ['chỉ giờ', { timeFrom: '00:00', timeTo: '23:59' }],
    ['giờ qua nửa đêm', { timeFrom: '22:00', timeTo: '06:00' }],
  ])('nhận %s', (_, when) => {
    const none = { weekdays: null, timeFrom: null, timeTo: null };
    expect(ok({ ...none, ...when })).toBe(true);
  });

  it.each([
    ['không có điều kiện', { weekdays: null, timeFrom: null, timeTo: null }],
    ['thiếu ngày kết thúc', { dateFrom: '2027-01-01' }],
    ['thiếu ngày bắt đầu', { dateTo: '2027-01-01' }],
    ['ngày ngược', { dateFrom: '2027-01-02', dateTo: '2027-01-01' }],
    ['ngày không có', { dateFrom: '2027-02-29', dateTo: '2027-03-01' }],
    ['năm 0000', { dateFrom: '0000-01-01', dateTo: '2027-01-01' }],
    ['thứ rỗng', { weekdays: [] }],
    ['thứ 0', { weekdays: [0] }],
    ['thứ 8', { weekdays: [8] }],
    ['thứ trùng', { weekdays: [6, 6] }],
    ['thứ lẻ', { weekdays: [1.5] }],
    ['thiếu giờ kết thúc', { timeTo: null }],
    ['thiếu giờ bắt đầu', { timeFrom: null }],
    ['giờ bằng nhau', { timeTo: '18:00' }],
    ['24:00', { timeTo: '24:00' }],
    ['giờ có giây', { timeTo: '22:00:00' }],
    ['tên trống', { name: '   ' }],
    ['tên quá dài', { name: 'a'.repeat(61) }],
    ['tên có ký tự điều khiển', { name: 'a\u0000b' }],
    ['tiền âm', { nightVnd: -1 }],
    ['tiền quá trần', { dayVnd: 1_000_000_001 }],
    ['gói giờ 25', { hourFirstHours: 25 }],
    ['trường lạ', { hotelId: VALID.roomTypeId }],
    ['bỏ trường thay vì null', { dateFrom: undefined }],
  ])('từ chối %s', (_, change) => {
    expect(ok(change)).toBe(false);
  });

  it('tên đúng 60 ký tự thì nhận', () => {
    expect(ok({ name: 'a'.repeat(60) })).toBe(true);
  });
});

describe('updateRateRuleSchema', () => {
  it('expectedUpdatedAt tuỳ chọn, vẫn kiểm điều kiện chéo', () => {
    const expectedUpdatedAt = '2026-12-24T01:02:03.456Z';
    expect(updateRateRuleSchema.parse(VALID)).toEqual(VALID);
    expect(updateRateRuleSchema.parse({ ...VALID, expectedUpdatedAt })).toEqual(
      { ...VALID, expectedUpdatedAt },
    );
    for (const change of [{ expectedUpdatedAt: 'hôm qua' }, { timeTo: null }]) {
      expect(
        updateRateRuleSchema.safeParse({ ...VALID, ...change }).success,
      ).toBe(false);
    }
  });
});
