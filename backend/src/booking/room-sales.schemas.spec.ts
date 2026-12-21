import { MAX_SALE_CAP_DAYS, saleCapSchema } from './room-sales.schemas.js';

const UUID = '3f2504e0-4f89-41d3-9a0c-0305e82c3301';
const DAY_MS = 24 * 3_600_000;
const start = '2026-12-20T08:00:00+07:00';
const base = {
  roomTypeId: UUID,
  startsAt: start,
  endsAt: '2026-12-20T22:00:00+07:00',
  rooms: 4,
};

describe('saleCapSchema', () => {
  it('nhận mốc kèm múi giờ và số phòng nguyên không âm', () => {
    const parsed = saleCapSchema.parse(base);
    expect(parsed.startsAt.toISOString()).toBe('2026-12-20T01:00:00.000Z');
    expect(parsed.rooms).toBe(4);
    expect(saleCapSchema.parse({ ...base, rooms: 0 }).rooms).toBe(0);
  });

  it.each([
    ['số âm', { rooms: -1 }],
    ['số lẻ', { rooms: 1.5 }],
    ['quá trần', { rooms: 1001 }],
    ['chuỗi', { rooms: '4' }],
    ['mốc cuối không sau mốc đầu', { endsAt: start }],
    ['thiếu múi giờ', { startsAt: '2026-12-20T08:00:00' }],
    ['trường lạ', { hotelId: UUID }],
  ])('từ chối %s', (_, change) => {
    expect(saleCapSchema.safeParse({ ...base, ...change }).success).toBe(false);
  });

  it(`mốc dài tối đa ${MAX_SALE_CAP_DAYS} ngày`, () => {
    const from = new Date(start).getTime();
    const ok = new Date(from + MAX_SALE_CAP_DAYS * DAY_MS).toISOString();
    const tooLong = new Date(
      from + MAX_SALE_CAP_DAYS * DAY_MS + 1000,
    ).toISOString();
    expect(saleCapSchema.safeParse({ ...base, endsAt: ok }).success).toBe(true);
    expect(saleCapSchema.safeParse({ ...base, endsAt: tooLong }).success).toBe(
      false,
    );
  });
});
