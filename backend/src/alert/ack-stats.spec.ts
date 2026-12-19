import { ACK_STATS_DAYS, ackStatsQuerySchema } from './ack-stats.js';

describe('ackStatsQuerySchema', () => {
  it('mac dinh 7 ngay khi thieu days', () => {
    expect(ackStatsQuerySchema.parse({})).toEqual({ days: 7 });
    expect(ACK_STATS_DAYS.default).toBe(7);
  });

  it.each([
    ['1', 1],
    ['7', 7],
    ['30', 30],
    [14, 14],
  ])('nhan days=%s (ep kieu tu chuoi)', (input, expected) => {
    expect(ackStatsQuerySchema.parse({ days: input })).toEqual({
      days: expected,
    });
  });

  it.each(['0', '31', '-1', 0, 31, '1.5', 'abc', 'NaN'])(
    'tu choi days=%s ngoai khoang 1-30 hoac khong nguyen',
    (input) => {
      expect(ackStatsQuerySchema.safeParse({ days: input }).success).toBe(
        false,
      );
    },
  );

  it('bao loi bang thong diep khoang ngay', () => {
    const result = ackStatsQuerySchema.safeParse({ days: '31' });
    expect(result.success).toBe(false);
    if (!result.success) {
      expect(result.error.issues[0]?.message).toBe('Số ngày từ 1 đến 30');
    }
  });

  it('strictObject: tu choi khoa la', () => {
    expect(ackStatsQuerySchema.safeParse({ days: '7', extra: 1 }).success).toBe(
      false,
    );
    expect(ackStatsQuerySchema.safeParse({ extra: 1 }).success).toBe(false);
  });
});
