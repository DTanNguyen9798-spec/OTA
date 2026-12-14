import { renderBookingWaiting } from './alert-provider.js';
import { DEFAULT_ALERT_CONFIG, readAlertConfig } from './alert.config.js';

describe('readAlertConfig', () => {
  it('mac dinh tat, 2 so, 20 tin/ngay', () => {
    expect(readAlertConfig({})).toEqual({
      config: DEFAULT_ALERT_CONFIG,
      problems: [],
    });
    expect(DEFAULT_ALERT_CONFIG).toMatchObject({
      provider: 'none',
      maxContacts: 2,
      dailyLimit: 20,
    });
  });

  it('doc so lieu tu bien moi truong', () => {
    const { config, problems } = readAlertConfig({
      ALERT_PROVIDER: 'fake',
      ALERT_MAX_CONTACTS: '3',
      ALERT_DAILY_LIMIT: '0',
    });
    expect(problems).toEqual([]);
    expect(config).toMatchObject({
      provider: 'fake',
      maxContacts: 3,
      dailyLimit: 0,
    });
  });

  it('fake bi tu choi khi NODE_ENV=production', () => {
    const { config, problems } = readAlertConfig({
      ALERT_PROVIDER: 'fake',
      NODE_ENV: 'production',
    });
    expect(config.provider).toBe('none');
    expect(problems).toHaveLength(1);
  });

  it('ten nha cung cap la thi tat han, so sai thi dung mac dinh', () => {
    const { config, problems } = readAlertConfig({
      ALERT_PROVIDER: 'esms',
      ALERT_MAX_CONTACTS: '2.5',
      ALERT_DAILY_LIMIT: '-1',
    });
    expect(config).toMatchObject({
      provider: 'none',
      maxContacts: 2,
      dailyLimit: 20,
    });
    expect(problems).toHaveLength(3);
  });
});

describe('renderBookingWaiting', () => {
  it('dung mau Q7, khong dau, vua mot SMS ke ca ma dai nhat', () => {
    expect(
      renderBookingWaiting({
        hotelCode: 'MAU',
        bookingCode: 'K7M2QX',
        waitingSince: '14:05',
      }),
    ).toBe('[MAU] Don K7M2QX cho nhan tu 14:05. Mo app Le tan de nhan don.');
    const longest = renderBookingWaiting({
      hotelCode: 'A'.repeat(16),
      bookingCode: 'K7M2QX',
      waitingSince: '23:59',
    });
    expect(longest.length).toBeLessThanOrEqual(160);
    expect(longest).toMatch(/^[\x20-\x7e]+$/);
  });
});
