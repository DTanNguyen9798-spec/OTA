import {
  type G2jSettlementLine,
  g2jSettlementQuerySchema,
  periodBounds,
  reportNotes,
  summarize,
} from './g2j-settlement.js';

const line = (o: Partial<G2jSettlementLine> = {}): G2jSettlementLine => ({
  bookingId: 'b',
  bookingCode: 'C',
  externalCode: null,
  bookingStatus: 'confirmed',
  nonRefundable: false,
  state: 'counted',
  settleOn: '2026-11-15',
  // Ví dụ của Richard: 200k, khách sạn giảm 10k, G2J bù 20k.
  commissionBaseVnd: 190_000,
  hotelCollectedVnd: 0,
  extraCollectedVnd: 0,
  commissionVnd: 30_780,
  serviceFeeVnd: 0,
  channelNetVnd: 159_220,
  bankingUnconfirmed: 0,
  ...o,
});

describe('periodBounds', () => {
  it('kỳ 1 là 01–15, kỳ 2 là 16–cuối tháng', () => {
    expect(periodBounds('2026-11', 1)).toEqual({
      from: '2026-11-01',
      to: '2026-11-15',
    });
    expect(periodBounds('2026-11', 2)).toEqual({
      from: '2026-11-16',
      to: '2026-11-30',
    });
    expect(periodBounds('2026-12', 2).to).toBe('2026-12-31');
  });

  it('tháng 2 năm nhuận và không nhuận', () => {
    expect(periodBounds('2028-02', 2).to).toBe('2028-02-29');
    expect(periodBounds('2027-02', 2).to).toBe('2027-02-28');
  });
});

describe('g2jSettlementQuerySchema', () => {
  it('nhận tháng và kỳ', () => {
    expect(
      g2jSettlementQuerySchema.parse({ month: '2026-11', half: '2' }),
    ).toEqual({ month: '2026-11', half: 2 });
  });

  it.each([
    { month: '2026-13', half: '1' },
    { month: '2026-1', half: '1' },
    { month: '0000-01', half: '1' },
    { month: '2026-11', half: '3' },
    { month: '2026-11' },
    { month: '2026-11', half: '1', hotelId: 'x' },
  ])('từ chối %j', (query) => {
    expect(g2jSettlementQuerySchema.safeParse(query).success).toBe(false);
  });
});

describe('summarize', () => {
  it('cộng các đơn đã làm tròn; DEBT = gốc − khách sạn thu', () => {
    const { totals, lines } = summarize([
      line(),
      // Khách trả tại khách sạn 170k: phí 3.000, khách sạn nợ kênh.
      line({
        hotelCollectedVnd: 170_000,
        serviceFeeVnd: 3_000,
        channelNetVnd: -13_780,
      }),
    ]);
    expect(totals).toEqual({
      bookings: 2,
      commissionBaseVnd: 380_000,
      debtVnd: 190_000 + 20_000,
      commissionVnd: 61_560,
      serviceFeeVnd: 3_000,
      channelNetVnd: 159_220 - 13_780,
    });
    // Công nợ ròng = DEBT − hoa hồng − phí dịch vụ, từng đơn.
    for (const l of lines) {
      expect(l.channelNetVnd).toBe(
        (l.debtVnd ?? 0) - (l.commissionVnd ?? 0) - (l.serviceFeeVnd ?? 0),
      );
    }
  });

  it('để riêng đơn cần xem, chưa xong, không tính; không cộng vào tổng', () => {
    const { totals, pending, lines } = summarize([
      line({ state: 'needs_review', commissionVnd: null, channelNetVnd: null }),
      // Đủ điều kiện tính nhưng thiếu điều khoản kênh.
      line({ commissionVnd: null, serviceFeeVnd: null, channelNetVnd: null }),
      line({ state: 'open', commissionVnd: null, channelNetVnd: null }),
      line({ state: 'not_counted', commissionVnd: null, channelNetVnd: null }),
    ]);
    expect(totals.bookings).toBe(0);
    expect(totals.channelNetVnd).toBe(0);
    expect(pending).toMatchObject({ needsReview: 2, open: 1, notCounted: 1 });
    expect(lines.every((l) => !l.inTotals && l.debtVnd === null)).toBe(true);
  });

  it('thu thêm tại quầy và chuyển khoản chưa duyệt chỉ được báo riêng', () => {
    const { totals, pending } = summarize([
      line({ extraCollectedVnd: 50_000, bankingUnconfirmed: 1 }),
      line({
        state: 'needs_review',
        extraCollectedVnd: 9_000,
        channelNetVnd: null,
      }),
    ]);
    expect(totals.channelNetVnd).toBe(159_220);
    expect(pending).toMatchObject({
      extraNotCommissionedVnd: 50_000,
      bookingsWithUnconfirmedBanking: 1,
    });
    expect(reportNotes(pending, 'semi_monthly', false)).toEqual(
      expect.arrayContaining([
        expect.stringContaining('chưa tính hoa hồng'),
        expect.stringContaining('chưa duyệt'),
        expect.stringContaining('cần xem'),
      ]),
    );
  });

  it('ghi chú khi điều khoản không ghi kỳ nửa tháng', () => {
    const { pending } = summarize([]);
    expect(reportNotes(pending, 'semi_monthly', false).join()).not.toContain(
      'semi_monthly',
    );
    expect(reportNotes(pending, null, false).join()).toContain('semi_monthly');
  });

  it('kỳ đã khoá và chưa khoá ghi chú khác nhau', () => {
    const { pending } = summarize([]);
    expect(reportNotes(pending, 'semi_monthly', true)[0]).toContain('đã khoá');
    expect(reportNotes(pending, 'semi_monthly', false)[0]).toContain(
      'chưa khoá',
    );
  });
});
