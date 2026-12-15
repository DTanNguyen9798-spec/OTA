import {
  putRoomRateSchema,
  RATE_KEYS,
  ROOM_RATE_LIMITS,
} from './room-rates.js';

const VALID = {
  hourFirstHours: 2,
  hourFirstVnd: 150_000,
  hourExtraVnd: 50_000,
  nightVnd: 300_000,
  dayVnd: 450_000,
};
const MONEY = RATE_KEYS.filter((k) => k !== 'hourFirstHours');

describe('ROOM_RATE_LIMITS', () => {
  it('so gio goi dau giong CHECK cua database', () => {
    expect(ROOM_RATE_LIMITS.hourFirstHours).toEqual({ min: 1, max: 24 });
  });

  it('tien khong am va nam trong so nguyen an toan', () => {
    expect(ROOM_RATE_LIMITS.vnd.min).toBe(0);
    expect(Number.isSafeInteger(ROOM_RATE_LIMITS.vnd.max)).toBe(true);
  });
});

describe('putRoomRateSchema', () => {
  it('nhan du nam truong', () => {
    expect(putRoomRateSchema.parse(VALID)).toEqual(VALID);
  });

  it.each([1, 24])('nhan hourFirstHours bien %i', (value) => {
    expect(
      putRoomRateSchema.parse({ ...VALID, hourFirstHours: value })
        .hourFirstHours,
    ).toBe(value);
  });

  it.each([0, 25, 1.5])('tu choi hourFirstHours %s', (value) => {
    const result = putRoomRateSchema.safeParse({
      ...VALID,
      hourFirstHours: value,
    });
    expect(result.success).toBe(false);
    expect(result.error?.issues[0]?.message).toBe(
      'Số giờ của gói giờ đầu từ 1 đến 24',
    );
  });

  describe.each(MONEY)('%s', (key) => {
    it.each([0, ROOM_RATE_LIMITS.vnd.max])('nhan %i', (value) => {
      expect(putRoomRateSchema.parse({ ...VALID, [key]: value })[key]).toBe(
        value,
      );
    });

    it.each([
      ['am', -1],
      ['qua tran', ROOM_RATE_LIMITS.vnd.max + 1],
      ['so le', 1000.5],
      ['chuoi so', '150000'],
      ['null', null],
      ['NaN', Number.NaN],
      ['Infinity', Number.POSITIVE_INFINITY],
      ['boolean', true],
    ])('tu choi %s', (_, value) => {
      const result = putRoomRateSchema.safeParse({ ...VALID, [key]: value });
      expect(result.success).toBe(false);
      expect(result.error?.issues[0]?.path).toEqual([key]);
    });

    it('tu choi khi thieu', () => {
      const body: Record<string, unknown> = { ...VALID };
      delete body[key];
      expect(putRoomRateSchema.safeParse(body).success).toBe(false);
    });
  });

  it('thong bao loi tien', () => {
    const result = putRoomRateSchema.safeParse({ ...VALID, nightVnd: -5 });
    expect(result.error?.issues[0]?.message).toBe(
      'Giá qua đêm là số nguyên VND từ 0 đến 1.000.000.000',
    );
  });

  it.each([
    ['rong', {}],
    ['truong la', { ...VALID, hotelId: 'x' }],
    ['roomTypeId trong than', { ...VALID, roomTypeId: 'x' }],
    ['null', null],
    ['mang', []],
    ['so', 1],
  ])('tu choi than: %s', (_, body) => {
    expect(putRoomRateSchema.safeParse(body).success).toBe(false);
  });
});
