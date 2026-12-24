import {
  type ChannelReportDbRow,
  channelReportQuerySchema,
  toChannelReport,
} from './channel-report.js';

const query = { from: '2026-12-01', to: '2026-12-31' };

const dbRow = (over: Partial<ChannelReportDbRow> = {}): ChannelReportDbRow => ({
  channelCode: 'ez_agoda',
  channelName: 'EZ Agoda',
  recBookings: 2,
  recValue: 1_000_000,
  recCollected: 200_000,
  recExtra: 50_000,
  recBanking: 1,
  recOpen: 1,
  recNotCounted: 1,
  recReview: 1,
  setBookings: 2,
  setCommission: 90_000,
  setFee: 3_000,
  setNet: 707_000,
  setMissing: 0,
  setOpen: 0,
  setReview: 0,
  setBanking: 0,
  hasTerms: true,
  isMessaging: false,
  ...over,
});

describe('channelReportQuerySchema', () => {
  it.each([
    { from: '2026-12-01', to: '2026-12-01' },
    { from: '2028-01-01', to: '2028-12-31' },
  ])('nhận %j', (q) => {
    expect(channelReportQuerySchema.safeParse(q).success).toBe(true);
  });

  it.each([
    { from: '2026-12-02', to: '2026-12-01' },
    { from: '2026-12-01' },
    { from: '2026-02-30', to: '2026-03-01' },
    { from: '2026-01-01', to: '2027-01-02' },
    { from: '1999-12-01', to: '1999-12-02' },
    { ...query, hotelId: 'x' },
  ])('từ chối %j', (q) => {
    expect(channelReportQuerySchema.safeParse(q).success).toBe(false);
  });
});

describe('toChannelReport', () => {
  it('cộng tổng mọi kênh theo ngày ghi nhận', () => {
    const report = toChannelReport(query, [
      dbRow(),
      dbRow({ channelCode: 'g2j', recValue: 300_000, recBookings: 1 }),
    ]);
    expect(report.totals).toEqual({
      bookings: 3,
      valueVnd: 1_300_000,
      hotelCollectedVnd: 400_000,
      extraCollectedVnd: 100_000,
      bookingsWithUnconfirmedBanking: 2,
      open: 2,
      notCounted: 2,
      needsReview: 2,
    });
  });

  it('không có đơn thì tổng 0, không có kênh', () => {
    const report = toChannelReport(query, []);
    expect(report.totals.valueVnd).toBe(0);
    expect(report.channels).toEqual([]);
  });

  it('một phần đơn thiếu điều khoản: giữ số đã tính, báo số đơn thiếu', () => {
    const [row] = toChannelReport(query, [dbRow({ setMissing: 1 })]).channels;
    expect(row.settled).toMatchObject({
      channelNetVnd: 707_000,
      missingTerms: 1,
    });
  });

  it('mọi đơn thiếu điều khoản: công nợ null, không phải 0', () => {
    const [row] = toChannelReport(query, [
      dbRow({ setBookings: 0, setNet: 0, setMissing: 2 }),
    ]).channels;
    expect(row.settled).toMatchObject({ channelNetVnd: null, missingTerms: 2 });
  });

  it('kênh khách trả thẳng không có công nợ, trừ khi có điều khoản', () => {
    const own = { channelCode: 'walk_in', setBookings: 0, setMissing: 3 };
    const [a, b, c] = toChannelReport(query, [
      dbRow({ ...own, hasTerms: false }),
      dbRow({ ...own, setBookings: 1 }),
      dbRow({ ...own, channelCode: 'zalo', isMessaging: true }),
    ]).channels;
    expect(a.settled).toBeNull();
    expect(b.settled).toMatchObject({ bookings: 1, missingTerms: 3 });
    // Đã khai mà thiếu số: chưa biết.
    expect(c.settled).toMatchObject({ channelNetVnd: null, missingTerms: 3 });
  });

  it('kênh nhắn tin theo cờ, không theo mã: kênh mới giống Zalo, Zalo không cờ thì như kênh thường', () => {
    const base = { setBookings: 0, setMissing: 3, hasTerms: false };
    const [fresh, zalo, plain] = toChannelReport(query, [
      dbRow({ ...base, channelCode: 'tiktok', isMessaging: true }),
      dbRow({ ...base, channelCode: 'zalo', isMessaging: false }),
      dbRow({ ...base, channelCode: 'traveloka', isMessaging: false }),
    ]).channels;
    expect(fresh.settled).toBeNull();
    expect(zalo.settled).toMatchObject({
      channelNetVnd: null,
      missingTerms: 3,
    });
    expect(plain.settled).toMatchObject({
      channelNetVnd: null,
      missingTerms: 3,
    });
  });
});
