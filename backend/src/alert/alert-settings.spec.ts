import {
  DAILY_LIMIT_BOUNDS,
  updateAlertSettingsSchema,
} from './alert-settings.js';

describe('DAILY_LIMIT_BOUNDS', () => {
  it('dung khoang nhu CHECK cua database', () => {
    expect(DAILY_LIMIT_BOUNDS).toEqual({ min: 0, max: 1000 });
  });
});

describe('updateAlertSettingsSchema', () => {
  it.each([
    [{ enabled: true }],
    [{ enabled: false }],
    [{ dailyLimit: 0 }],
    [{ dailyLimit: 1000 }],
    [{ dailyLimit: null }],
    [{ enabled: true, dailyLimit: 5 }],
  ])('nhan %j', (body) => {
    expect(updateAlertSettingsSchema.parse(body)).toEqual(body);
  });

  it.each([
    ['rong', {}],
    ['han muc am', { dailyLimit: -1 }],
    ['han muc qua tran', { dailyLimit: 1001 }],
    ['han muc so le', { dailyLimit: 2.5 }],
    ['han muc chuoi', { dailyLimit: '5' }],
    ['enabled chuoi', { enabled: 'true' }],
    ['enabled null', { enabled: null }],
    ['truong la', { enabled: true, hotelId: 'x' }],
    ['enabledAt tu client', { enabledAt: '2026-01-01T00:00:00Z' }],
  ])('tu choi %s', (_, body) => {
    expect(updateAlertSettingsSchema.safeParse(body).success).toBe(false);
  });

  it('loi han muc bao dung thong bao', () => {
    const result = updateAlertSettingsSchema.safeParse({ dailyLimit: 2000 });
    expect(result.error?.issues[0]?.message).toBe(
      'Hạn mức tin mỗi ngày từ 0 đến 1000',
    );
  });
});
