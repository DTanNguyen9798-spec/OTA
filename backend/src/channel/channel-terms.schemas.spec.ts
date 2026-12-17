import {
  createChannelTermsSchema,
  hotelCodeParamSchema,
} from './channel-terms.schemas.js';

const full = {
  channelCode: 'g2j',
  effectiveFrom: '2027-02-01',
  commissionBps: 1620,
  serviceFeeVnd: 3000,
  settlementCycle: 'semi_monthly',
  freeCancelMinutes: 0,
};

describe('createChannelTermsSchema', () => {
  it('nhận đủ trường; null = chưa biết', () => {
    expect(createChannelTermsSchema.parse(full)).toEqual(full);
    const unknown = {
      ...full,
      commissionBps: null,
      serviceFeeVnd: null,
      settlementCycle: null,
      freeCancelMinutes: null,
    };
    expect(createChannelTermsSchema.parse(unknown)).toEqual(unknown);
  });

  it('giá trị biên hợp lệ', () => {
    for (const patch of [
      { commissionBps: 0 },
      { commissionBps: 10_000 },
      { serviceFeeVnd: 1_000_000_000 },
      { settlementCycle: 'monthly' },
      { freeCancelMinutes: 2_147_483_647 },
    ]) {
      expect(
        createChannelTermsSchema.safeParse({ ...full, ...patch }).success,
      ).toBe(true);
    }
  });

  it.each([
    // Thiếu trường: không tự điền 0 hay null thay người nhập.
    [{ commissionBps: undefined }],
    [{ serviceFeeVnd: undefined }],
    [{ settlementCycle: undefined }],
    [{ freeCancelMinutes: undefined }],
    [{ effectiveFrom: undefined }],
    [{ channelCode: undefined }],
    [{ commissionBps: -1 }],
    [{ commissionBps: 10_001 }],
    [{ commissionBps: 16.2 }],
    [{ commissionBps: '1620' }],
    [{ serviceFeeVnd: -1 }],
    [{ serviceFeeVnd: 1_000_000_001 }],
    [{ settlementCycle: 'weekly' }],
    [{ freeCancelMinutes: -1 }],
    [{ freeCancelMinutes: 2_147_483_648 }],
    [{ effectiveFrom: '2027-02-30' }],
    [{ effectiveFrom: '01/02/2027' }],
    [{ effectiveFrom: '2027-02-01T00:00:00Z' }],
    [{ channelCode: 'G2J' }],
    [{ hotelId: '00000000-0000-4000-8000-000000000001' }],
  ])('từ chối %j', (patch) => {
    const body: Record<string, unknown> = { ...full, ...patch };
    for (const key of Object.keys(patch)) {
      if (body[key] === undefined) delete body[key];
    }
    expect(createChannelTermsSchema.safeParse(body).success).toBe(false);
  });
});

describe('hotelCodeParamSchema', () => {
  it('chuẩn hoá chữ hoa như lúc đăng nhập', () => {
    expect(hotelCodeParamSchema.parse('mau')).toBe('MAU');
  });

  it.each(['', 'M', "MAU' OR 1=1", '../x'])('từ chối %j', (code) => {
    expect(hotelCodeParamSchema.safeParse(code).success).toBe(false);
  });
});
