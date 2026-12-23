import { Logger } from '@nestjs/common';
import type pg from 'pg';
import { vi } from 'vitest';
import type { DatabaseService } from '../database/database.service.js';
import {
  DEFAULT_ATTEMPT_LIMIT,
  FAKE_VERIFICATION_PROOF,
  FakeVerificationProvider,
  readGuestVerification,
  GuestVerifier,
  readProof,
  type VerificationProvider,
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

  it('bật OTP hoặc cọc với nhà cung cấp giả ở development/test', () => {
    for (const NODE_ENV of ['development', 'test']) {
      expect(
        readGuestVerification({
          GUEST_VERIFICATION_MODE: 'otp',
          GUEST_VERIFICATION_PROVIDER: 'fake',
          NODE_ENV,
        }).mode,
      ).toBe('otp');
      expect(
        readGuestVerification({
          GUEST_VERIFICATION_MODE: 'deposit',
          GUEST_VERIFICATION_PROVIDER: 'fake',
          GUEST_DEPOSIT_VND: '50000',
          NODE_ENV,
        }),
      ).toMatchObject({ mode: 'deposit', amountVnd: 50000 });
    }
  });

  it('fake bị từ chối khi NODE_ENV khác development/test hoặc thiếu', () => {
    for (const NODE_ENV of [undefined, '', 'production', 'staging', 'Test']) {
      for (const mode of ['otp', 'deposit']) {
        expect(() =>
          readGuestVerification({
            GUEST_VERIFICATION_MODE: mode,
            GUEST_VERIFICATION_PROVIDER: 'fake',
            GUEST_DEPOSIT_VND: '50000',
            NODE_ENV,
          }),
        ).toThrow(/NODE_ENV/);
      }
    }
  });

  it('sai dạng thì báo lỗi, không tự đặt số tiền cọc', () => {
    const fake = { GUEST_VERIFICATION_PROVIDER: 'fake', NODE_ENV: 'test' };
    for (const env of [
      { GUEST_VERIFICATION_MODE: 'sms', NODE_ENV: 'test' },
      { GUEST_VERIFICATION_MODE: 'otp', NODE_ENV: 'test' },
      {
        GUEST_VERIFICATION_MODE: 'otp',
        GUEST_VERIFICATION_PROVIDER: 'momo',
        NODE_ENV: 'test',
      },
      { GUEST_VERIFICATION_MODE: 'deposit', ...fake },
      { GUEST_VERIFICATION_MODE: 'deposit', GUEST_DEPOSIT_VND: '0', ...fake },
      { GUEST_VERIFICATION_MODE: 'deposit', GUEST_DEPOSIT_VND: '1.5', ...fake },
    ]) {
      expect(() => readGuestVerification(env)).toThrow();
    }
  });

  it('nhà cung cấp giả chỉ nhận bằng chứng giả, mã tham chiếu là chính bằng chứng', async () => {
    const fake = new FakeVerificationProvider();
    const base = {
      mode: 'otp' as const,
      device: Buffer.alloc(32),
      hotelId: 'h',
      signal: new AbortController().signal,
    };
    for (const proof of [FAKE_VERIFICATION_PROOF, 'fake-ok-2', 'fake-ok-a_b']) {
      expect(await fake.check({ ...base, proof })).toEqual({
        valid: true,
        reference: proof,
      });
    }
    for (const proof of ['sai', 'fake-ok-', 'fake-okk', 'fake-ok-a b']) {
      expect(await fake.check({ ...base, proof })).toEqual({ valid: false });
    }
    for (const proof of ['fake-loi', 'fake-loi-1']) {
      await expect(fake.check({ ...base, proof })).rejects.toThrow();
    }
  });

  it('số lần thử: mặc định, chỉnh được, sai dạng thì báo lỗi', () => {
    const env = {
      GUEST_VERIFICATION_MODE: 'otp',
      GUEST_VERIFICATION_PROVIDER: 'fake',
      NODE_ENV: 'test',
    };
    expect(readGuestVerification(env)).toMatchObject({
      attempts: DEFAULT_ATTEMPT_LIMIT,
    });
    expect(
      readGuestVerification({
        ...env,
        GUEST_VERIFICATION_MAX_ATTEMPTS: '3',
        GUEST_VERIFICATION_WINDOW_MINUTES: '15',
      }),
    ).toMatchObject({
      attempts: { max: 3, windowMinutes: 15, maxProviderErrors: 10 },
    });
    expect(
      readGuestVerification({
        ...env,
        GUEST_VERIFICATION_MAX_PROVIDER_ERRORS: '0',
      }),
    ).toMatchObject({ attempts: { maxProviderErrors: 0 } });
    for (const bad of [
      { GUEST_VERIFICATION_MAX_PROVIDER_ERRORS: '-1' },
      { GUEST_VERIFICATION_MAX_PROVIDER_ERRORS: '1001' },
      { GUEST_VERIFICATION_MAX_ATTEMPTS: '0' },
      { GUEST_VERIFICATION_MAX_ATTEMPTS: '1.5' },
      { GUEST_VERIFICATION_MAX_ATTEMPTS: '1001' },
      { GUEST_VERIFICATION_WINDOW_MINUTES: '0' },
      { GUEST_VERIFICATION_WINDOW_MINUTES: '10081' },
    ]) {
      expect(() => readGuestVerification({ ...env, ...bad })).toThrow(
        /GUEST_VERIFICATION_/,
      );
    }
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
      providerName: 'fake',
      provider: new FakeVerificationProvider(),
      attempts: DEFAULT_ATTEMPT_LIMIT,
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

  describe('GuestVerifier: kiểm ngoài transaction, trong transaction chỉ tra kết quả', () => {
    const device = Buffer.alloc(32, 1);
    const limit = { count: 2, days: 90 };
    const setup = (
      noShows: number,
      attempts: number,
      check?: () => unknown,
      timeoutMs?: number,
    ) => {
      const providerCheck = vi.fn(
        check ?? (() => Promise.resolve({ valid: true, reference: 'ref-1' })),
      );
      const provider: VerificationProvider = {
        check: providerCheck as VerificationProvider['check'],
      };
      const verifier = new GuestVerifier(
        {
          mode: 'otp',
          providerName: 'fake',
          provider,
          attempts: { max: 3, windowMinutes: 60, maxProviderErrors: 2 },
        },
        timeoutMs,
      );
      const query = vi.fn((sql: string) =>
        Promise.resolve(
          sql.includes('guest_verification_attempts')
            ? [{ attempts, windowStart: '2026-12-16 10:00:00.123456+00' }]
            : [{ n: noShows }],
        ),
      );
      const db = { query } as unknown as DatabaseService;
      return { verifier, provider: { check: providerCheck }, query, db };
    };

    it('không có bằng chứng hoặc máy không bị chặn: không gọi nhà cung cấp, không tính lần thử', async () => {
      const { verifier, provider, query, db } = setup(1, 1);
      expect(await verifier.check(db, limit, device, 'h', undefined)).toEqual({
        kind: 'none',
      });
      expect(await verifier.check(db, limit, device, 'h', 'x')).toEqual({
        kind: 'none',
      });
      expect(provider.check).not.toHaveBeenCalled();
      expect(query).toHaveBeenCalledTimes(1);
    });

    it('máy bị chặn: gọi nhà cung cấp, trả bản băm mã tham chiếu', async () => {
      const { verifier, provider, db } = setup(2, 3);
      const result = await verifier.check(db, limit, device, 'h', 'x');
      expect(provider.check).toHaveBeenCalledOnce();
      expect(result).toMatchObject({ kind: 'passed', provider: 'fake' });
      expect(verifier.require(result)).toBe(result);
    });

    it('bằng chứng sai: tính lần thử, không trả lại', async () => {
      const { verifier, query, db } = setup(2, 1, () =>
        Promise.resolve({ valid: false }),
      );
      expect(await verifier.check(db, limit, device, 'h', 'x')).toEqual({
        kind: 'failed',
      });
      expect(query).toHaveBeenCalledTimes(2);
    });

    it('quá số lần thử: không gọi nhà cung cấp, coi như sai', async () => {
      const { verifier, provider, db } = setup(2, 4);
      const result = await verifier.check(db, limit, device, 'h', 'x');
      expect(provider.check).not.toHaveBeenCalled();
      expect(result).toEqual({ kind: 'failed' });
      expect(() => verifier.require(result)).toThrow(
        expect.objectContaining({
          response: expect.objectContaining({
            errorCode: 'verification_required',
          }),
        }),
      );
    });

    it('nhà cung cấp lỗi: 503 để app thử lại, không coi là hợp lệ, trả lại lần thử trong trần lỗi', async () => {
      const { verifier, query, db } = setup(2, 1, () =>
        Promise.reject(new Error('timeout')),
      );
      const result = await verifier.check(db, limit, device, 'h', 'x');
      expect(result).toEqual({ kind: 'unavailable' });
      const [sql, params] = query.mock.calls[2] as unknown as [
        string,
        unknown[],
      ];
      expect(sql).toMatch(/attempts = attempts - 1/);
      expect(sql).toMatch(/provider_errors < \$3/);
      expect(params).toEqual([device, '2026-12-16 10:00:00.123456+00', 2]);
      expect(() => verifier.require(result)).toThrow(
        expect.objectContaining({
          response: expect.objectContaining({
            errorCode: 'verification_unavailable',
          }),
        }),
      );
    });

    it.each([
      [
        Object.assign(new Error('gửi tới 0901234567 lỗi'), {
          code: 'ECONNRESET',
        }),
        'Error ECONNRESET',
      ],
      [Object.assign(new Error('x'), { code: 'to_0901_234_567' }), 'Error'],
      [Object.assign(new Error('x'), { name: 'Lỗi 0901234567' }), 'không rõ'],
      ['0901234567', 'không rõ'],
    ])('log lỗi nhà cung cấp chỉ có tên và mã lỗi (%#)', async (error, logged) => {
      const warn = vi
        .spyOn(Logger.prototype, 'warn')
        .mockImplementation(() => undefined);
      try {
        const { verifier, db } = setup(2, 1, () => Promise.reject(error));
        await verifier.check(db, limit, device, 'h', 'x');
        expect(warn.mock.calls).toEqual([[`Nhà cung cấp fake lỗi: ${logged}`]]);
      } finally {
        warn.mockRestore();
      }
    });

    it('log quá hạn chờ là TimeoutError', async () => {
      const warn = vi
        .spyOn(Logger.prototype, 'warn')
        .mockImplementation(() => undefined);
      try {
        const { verifier, db } = setup(2, 1, () => new Promise(() => {}), 20);
        await verifier.check(db, limit, device, 'h', 'x');
        expect(warn.mock.calls).toEqual([
          ['Nhà cung cấp fake lỗi: TimeoutError'],
        ]);
      } finally {
        warn.mockRestore();
      }
    });

    it('nhà cung cấp quá hạn chờ: huỷ lời gọi, 503 như lỗi, kết quả về muộn bị bỏ qua', async () => {
      let signal: AbortSignal | undefined;
      const { verifier, query, db } = setup(
        2,
        1,
        (request?: { signal: AbortSignal }) => {
          signal = request?.signal;
          // Không bao giờ trả lời (hoặc trả "hợp lệ" quá muộn).
          return new Promise((resolve) =>
            setTimeout(() => resolve({ valid: true, reference: 'muon' }), 200),
          );
        },
        20,
      );
      const result = await verifier.check(db, limit, device, 'h', 'x');
      expect(result).toEqual({ kind: 'unavailable' });
      expect(signal?.aborted).toBe(true);
      const [sql] = query.mock.calls[2] as unknown as [string];
      expect(sql).toMatch(/attempts = attempts - 1/);
      expect(() => verifier.require(result)).toThrow(
        expect.objectContaining({
          response: expect.objectContaining({
            errorCode: 'verification_unavailable',
          }),
        }),
      );
    });

    describe('tiêu bằng chứng và dùng lại cọc', () => {
      const proof = {
        kind: 'passed' as const,
        provider: 'fake',
        reference: Buffer.alloc(32, 2),
      };
      const provider: VerificationProvider = {
        check: () => Promise.resolve({ valid: false }),
      };
      const deposit = new GuestVerifier({
        mode: 'deposit',
        amountVnd: 50_000,
        providerName: 'fake',
        provider,
        attempts: { max: 3, windowMinutes: 60, maxProviderErrors: 2 },
      });
      const otp = new GuestVerifier({
        mode: 'otp',
        providerName: 'fake',
        provider,
        attempts: { max: 3, windowMinutes: 60, maxProviderErrors: 2 },
      });
      /** `inserted`: INSERT có ghi được dòng mới; `movable`: chỗ cũ dùng lại được. */
      const transaction = (inserted: boolean, movable: string | null) => {
        const query = vi.fn((sql: string, _params?: unknown[]) => {
          if (sql.includes('INSERT INTO guest_verifications')) {
            return Promise.resolve({ rowCount: inserted ? 1 : 0, rows: [] });
          }
          if (sql.includes('SELECT v.booking_id')) {
            const rows = movable ? [{ from: movable }] : [];
            return Promise.resolve({ rowCount: rows.length, rows });
          }
          return Promise.resolve({ rowCount: 1, rows: [] });
        });
        return { query, tx: { query } as unknown as pg.PoolClient };
      };
      const required = expect.objectContaining({
        response: expect.objectContaining({
          errorCode: 'verification_required',
        }),
      });

      it('bằng chứng mới: ghi kèm số tiền cọc, không chuyển gì', async () => {
        const { query, tx } = transaction(true, null);
        await deposit.consume(tx, proof, 'moi');
        expect(query).toHaveBeenCalledOnce();
        expect(query.mock.calls[0][1]).toEqual([
          'fake',
          proof.reference,
          'moi',
          50_000,
        ]);
      });

      it('OTP: không lưu số tiền, đã tiêu thì không bao giờ dùng lại', async () => {
        const { query, tx } = transaction(false, 'cu');
        await expect(otp.consume(tx, proof, 'moi')).rejects.toThrow(required);
        expect(query).toHaveBeenCalledOnce();
        expect(query.mock.calls[0][1]).toEqual([
          'fake',
          proof.reference,
          'moi',
          null,
        ]);
      });

      it('cọc đã tiêu, chỗ cũ dùng lại được: chuyển sang chỗ mới và ghi dấu vết', async () => {
        const { query, tx } = transaction(false, 'cu');
        await deposit.consume(tx, proof, 'moi');
        const sqls = query.mock.calls.map(([sql]) => sql);
        expect(sqls[1]).toMatch(/old\.status = 'expired'/);
        expect(sqls[1]).toMatch(/FOR UPDATE OF v/);
        expect(query.mock.calls[1][1]).toEqual([
          'fake',
          proof.reference,
          'moi',
          50_000,
        ]);
        expect(sqls[2]).toMatch(/UPDATE guest_verifications SET booking_id/);
        expect(query.mock.calls[2][1]).toEqual([
          'fake',
          proof.reference,
          'moi',
          'cu',
        ]);
        expect(sqls[3]).toMatch(/INSERT INTO guest_verification_moves/);
        expect(query.mock.calls[3][1]).toEqual([
          'fake',
          proof.reference,
          'cu',
          'moi',
        ]);
      });

      it('cọc đã tiêu mà chỗ cũ không dùng lại được: từ chối, không đổi gì', async () => {
        const { query, tx } = transaction(false, null);
        await expect(deposit.consume(tx, proof, 'moi')).rejects.toThrow(
          required,
        );
        expect(query).toHaveBeenCalledTimes(2);
      });
    });

    it('đang tắt: máy bị chặn nhận booking_restricted', () => {
      const verifier = new GuestVerifier({ mode: 'off' });
      expect(() => verifier.require({ kind: 'none' })).toThrow(
        expect.objectContaining({
          response: expect.objectContaining({
            errorCode: 'booking_restricted',
          }),
        }),
      );
    });
  });
});
