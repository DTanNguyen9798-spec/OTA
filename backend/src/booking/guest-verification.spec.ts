import {
  FAKE_VERIFICATION_PROOF,
  FakeVerificationProvider,
  readGuestVerification,
  readProof,
  verificationRequired,
} from './guest-verification.js';

describe('cọc/OTP cho máy bị chặn', () => {
  it('mặc định tắt, không cần nhà cung cấp', () => {
    expect(readGuestVerification({})).toEqual({ mode: 'off' });
    expect(readGuestVerification({ GUEST_VERIFICATION_MODE: ' ' })).toEqual({
      mode: 'off',
    });
    expect(
      readGuestVerification({
        GUEST_VERIFICATION_MODE: 'off',
        GUEST_VERIFICATION_PROVIDER: 'fake',
        NODE_ENV: 'production',
      }),
    ).toEqual({ mode: 'off' });
  });

  it('bật OTP hoặc cọc với nhà cung cấp giả', () => {
    expect(
      readGuestVerification({
        GUEST_VERIFICATION_MODE: 'otp',
        GUEST_VERIFICATION_PROVIDER: 'fake',
      }).mode,
    ).toBe('otp');
    expect(
      readGuestVerification({
        GUEST_VERIFICATION_MODE: 'deposit',
        GUEST_VERIFICATION_PROVIDER: 'fake',
        GUEST_DEPOSIT_VND: '50000',
      }),
    ).toMatchObject({ mode: 'deposit', amountVnd: 50000 });
  });

  it('fake bị từ chối khi NODE_ENV=production', () => {
    for (const mode of ['otp', 'deposit']) {
      expect(() =>
        readGuestVerification({
          GUEST_VERIFICATION_MODE: mode,
          GUEST_VERIFICATION_PROVIDER: 'fake',
          GUEST_DEPOSIT_VND: '50000',
          NODE_ENV: 'production',
        }),
      ).toThrow(/production/);
    }
  });

  it('sai dạng thì báo lỗi, không tự đặt số tiền cọc', () => {
    for (const env of [
      { GUEST_VERIFICATION_MODE: 'sms' },
      { GUEST_VERIFICATION_MODE: 'otp' },
      { GUEST_VERIFICATION_MODE: 'otp', GUEST_VERIFICATION_PROVIDER: 'momo' },
      {
        GUEST_VERIFICATION_MODE: 'deposit',
        GUEST_VERIFICATION_PROVIDER: 'fake',
      },
      {
        GUEST_VERIFICATION_MODE: 'deposit',
        GUEST_VERIFICATION_PROVIDER: 'fake',
        GUEST_DEPOSIT_VND: '0',
      },
      {
        GUEST_VERIFICATION_MODE: 'deposit',
        GUEST_VERIFICATION_PROVIDER: 'fake',
        GUEST_DEPOSIT_VND: '1.5',
      },
    ]) {
      expect(() => readGuestVerification(env)).toThrow();
    }
  });

  it('nhà cung cấp giả chỉ nhận đúng bằng chứng giả', async () => {
    const fake = new FakeVerificationProvider();
    const base = {
      mode: 'otp' as const,
      device: Buffer.alloc(32),
      hotelId: 'h',
    };
    expect(await fake.verify({ ...base, proof: FAKE_VERIFICATION_PROOF })).toBe(
      true,
    );
    expect(await fake.verify({ ...base, proof: 'sai' })).toBe(false);
  });

  it('header rỗng, quá dài hoặc không phải chuỗi thì bỏ qua', () => {
    expect(readProof(undefined)).toBeUndefined();
    expect(readProof('  ')).toBeUndefined();
    expect(readProof(['a'])).toBeUndefined();
    expect(readProof('x'.repeat(513))).toBeUndefined();
    expect(readProof(' fake-ok ')).toBe('fake-ok');
  });

  it('lỗi 403 nói cần gì, không nói lý do hay số lần', () => {
    const body = verificationRequired({
      mode: 'deposit',
      amountVnd: 50000,
      provider: new FakeVerificationProvider(),
    }).getResponse();
    expect(body).toMatchObject({
      statusCode: 403,
      errorCode: 'verification_required',
      verification: { kind: 'deposit', amountVnd: 50000 },
    });
    expect((body as { message: string }).message).not.toMatch(
      /không đến|no.?show|\d/i,
    );
  });
});
