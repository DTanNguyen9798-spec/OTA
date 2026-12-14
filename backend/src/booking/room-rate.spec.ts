import { quoteVnd, type RoomRate } from './room-rate.js';

const rate: RoomRate = {
  hourFirstHours: 2,
  hourFirstVnd: 150_000,
  hourExtraVnd: 40_000,
  nightVnd: 300_000,
  dayVnd: 450_000,
};
const start = new Date('2027-01-10T14:00:00+07:00');
const after = (minutes: number) => new Date(start.getTime() + minutes * 60_000);

describe('quoteVnd', () => {
  it('theo giờ: trong gói giờ đầu thì giá trọn gói', () => {
    expect(quoteVnd(rate, 'hour', start, after(60))).toBe(150_000);
    expect(quoteVnd(rate, 'hour', start, after(120))).toBe(150_000);
  });

  it('theo giờ: mỗi giờ thêm cộng giá giờ thêm, giờ lẻ tính tròn một giờ', () => {
    expect(quoteVnd(rate, 'hour', start, after(180))).toBe(190_000);
    expect(quoteVnd(rate, 'hour', start, after(150))).toBe(190_000);
    expect(quoteVnd(rate, 'hour', start, after(8 * 60))).toBe(390_000);
  });

  it('qua đêm và theo ngày: giá một đêm, không phụ thuộc giờ', () => {
    const night = [
      new Date('2027-01-10T22:00:00+07:00'),
      new Date('2027-01-11T12:00:00+07:00'),
    ] as const;
    expect(quoteVnd(rate, 'night', ...night)).toBe(300_000);
    expect(quoteVnd(rate, 'day', start, night[1])).toBe(450_000);
  });

  it('giá 0 vẫn là giá, không phải chưa có giá', () => {
    const free = { ...rate, hourFirstVnd: 0, hourExtraVnd: 0 };
    expect(quoteVnd(free, 'hour', start, after(300))).toBe(0);
  });
});
