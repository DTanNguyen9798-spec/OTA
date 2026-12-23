import { lateAcksQuerySchema } from './late-acks.js';

describe('lateAcksQuerySchema', () => {
  it('nhan thang dung dang', () => {
    expect(lateAcksQuerySchema.parse({ month: '2026-12' })).toEqual({
      month: '2026-12',
    });
  });

  it.each([
    {},
    { month: '2026-13' },
    { month: '2026-1' },
    { month: '1999-12' },
    { month: '2026-12-01' },
    { month: ['2026-12'] },
    { month: '2026-12', hotelId: 'x' },
  ])('tu choi %j', (input) => {
    expect(lateAcksQuerySchema.safeParse(input).success).toBe(false);
  });
});
