import { createVerify, generateKeyPairSync } from 'node:crypto';
import { buildMessage, FcmClient } from './fcm.client.js';
import { readFcmCredentials } from './push.config.js';

// Khoá sinh ra trong test, không phải khoá thật.
const { privateKey, publicKey } = generateKeyPairSync('rsa', {
  modulusLength: 2048,
});
const credentials = {
  projectId: 'du-an-thu',
  clientEmail: 'fcm@du-an-thu.iam.gserviceaccount.com',
  privateKey: privateKey.export({ type: 'pkcs8', format: 'pem' }).toString(),
};
const TOKEN = 'may-le-tan-'.padEnd(40, 'x');
const BOOKING = '11111111-2222-4333-8444-555555555555';

const json = (status: number, body: object) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  });

function fakeHttp(...sendResponses: Response[]) {
  const calls: { url: string; init: RequestInit }[] = [];
  const http = vi.fn((url: string, init?: RequestInit) => {
    calls.push({ url: url, init: init ?? {} });
    if (url.startsWith('https://oauth2.googleapis.com/')) {
      return Promise.resolve(
        json(200, { access_token: 'truy-cap-1', expires_in: 3600 }),
      );
    }
    return Promise.resolve(sendResponses.shift() ?? json(200, {}));
  });
  return { http: http as unknown as typeof fetch, calls };
}

const signal = () => AbortSignal.timeout(5_000);

describe('readFcmCredentials', () => {
  it('chua dat bien thi tat, khong loi', () => {
    expect(readFcmCredentials({})).toMatchObject({ credentials: null });
  });

  it('file khong doc duoc hoac sai dang thi tat, khong in noi dung file', () => {
    const missing = readFcmCredentials(
      { FCM_SERVICE_ACCOUNT_FILE: 'khong-co.json' },
      () => {
        throw new Error('ENOENT');
      },
    );
    expect(missing.credentials).toBeNull();
    const wrong = readFcmCredentials(
      { FCM_SERVICE_ACCOUNT_FILE: 'google-services.json' },
      () => '{"project_info":{"project_id":"bi-mat-123"}}',
    );
    expect(wrong.credentials).toBeNull();
    expect(wrong.problem).not.toContain('bi-mat-123');
  });

  it('doc khoa tai khoan dich vu', () => {
    const file = JSON.stringify({
      type: 'service_account',
      project_id: credentials.projectId,
      client_email: credentials.clientEmail,
      private_key: credentials.privateKey,
    });
    expect(
      readFcmCredentials({ FCM_SERVICE_ACCOUNT_FILE: 'k.json' }, () => file),
    ).toEqual({ credentials });
  });
});

describe('FcmClient', () => {
  it('may cung don da het han khong de lai luot xin token hong cho don sau', async () => {
    let tokenCalls = 0;
    const http = vi.fn((url: string, init?: RequestInit) => {
      if (!url.startsWith('https://oauth2.googleapis.com/')) {
        return Promise.resolve(json(200, {}));
      }
      const own = init!.signal!;
      if (own.aborted) return Promise.reject(own.reason as Error);
      if (++tokenCalls === 1) {
        // Lần đầu treo tới khi hết hạn.
        return new Promise<Response>((_, reject) => {
          own.addEventListener('abort', () => reject(own.reason as Error));
        });
      }
      return Promise.resolve(
        json(200, { access_token: 'truy-cap-2', expires_in: 3600 }),
      );
    });
    const client = new FcmClient(credentials, http as unknown as typeof fetch);
    const first = new AbortController();
    const message = { token: TOKEN, bookingId: BOOKING };

    const a1 = client.send(message, first.signal);
    const a2 = client.send(message, first.signal);
    const b = client.send(message, signal());
    first.abort();

    await expect(b).resolves.toEqual({ outcome: 'sent' });
    await expect(a1).resolves.toMatchObject({ outcome: 'failed' });
    await expect(a2).resolves.toMatchObject({ outcome: 'failed' });
  });

  it('ky JWT dung, gui toi dung du an, dung lai access token', async () => {
    const { http, calls } = fakeHttp();
    const client = new FcmClient(credentials, http);
    await expect(
      client.send({ token: TOKEN, bookingId: BOOKING }, signal()),
    ).resolves.toEqual({ outcome: 'sent' });
    await client.send({ token: TOKEN, bookingId: BOOKING }, signal());

    const auth = calls.filter((c) => c.url.includes('oauth2'));
    expect(auth).toHaveLength(1);
    const assertion = new URLSearchParams(auth[0].init.body as string).get(
      'assertion',
    )!;
    const [header, claims, signature] = assertion.split('.');
    expect(
      createVerify('RSA-SHA256')
        .update(`${header}.${claims}`)
        .verify(publicKey, Buffer.from(signature, 'base64url')),
    ).toBe(true);
    expect(
      JSON.parse(Buffer.from(claims, 'base64url').toString()),
    ).toMatchObject({
      iss: credentials.clientEmail,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
    });

    const sends = calls.filter((c) => c.url.includes('fcm.googleapis.com'));
    expect(sends).toHaveLength(2);
    expect(sends[0].url).toBe(
      'https://fcm.googleapis.com/v1/projects/du-an-thu/messages:send',
    );
    expect(
      (sends[0].init.headers as Record<string, string>).authorization,
    ).toBe('Bearer truy-cap-1');
  });

  it('token het han hoac sai dang thi bao invalid_token', async () => {
    const { http } = fakeHttp(
      json(404, {
        error: {
          status: 'NOT_FOUND',
          details: [{ errorCode: 'UNREGISTERED' }],
        },
      }),
      json(400, {
        error: {
          status: 'INVALID_ARGUMENT',
          message:
            'The registration token is not a valid FCM registration token',
        },
      }),
    );
    const client = new FcmClient(credentials, http);
    for (let i = 0; i < 2; i++) {
      expect(
        (await client.send({ token: TOKEN, bookingId: BOOKING }, signal()))
          .outcome,
      ).toBe('invalid_token');
    }
  });

  it('dat nham khoa du an khac (SENDER_ID_MISMATCH) thi khong xoa token', async () => {
    const { http } = fakeHttp(
      json(403, {
        error: {
          status: 'PERMISSION_DENIED',
          details: [{ errorCode: 'SENDER_ID_MISMATCH' }],
        },
      }),
    );
    const client = new FcmClient(credentials, http);
    expect(
      await client.send({ token: TOKEN, bookingId: BOOKING }, signal()),
    ).toEqual({ outcome: 'failed', code: '403_SENDER_ID_MISMATCH' });
  });

  it('loi khac (quota, may chu, mang, noi dung sai) thi khong xoa token', async () => {
    const { http } = fakeHttp(
      json(429, { error: { details: [{ errorCode: 'QUOTA_EXCEEDED' }] } }),
      json(503, { error: { details: [{ errorCode: 'UNAVAILABLE' }] } }),
      json(400, {
        error: { status: 'INVALID_ARGUMENT', message: 'Invalid JSON payload' },
      }),
    );
    const client = new FcmClient(credentials, http);
    const outcomes = [];
    for (let i = 0; i < 3; i++) {
      outcomes.push(
        await client.send({ token: TOKEN, bookingId: BOOKING }, signal()),
      );
    }
    expect(outcomes).toEqual([
      { outcome: 'failed', code: '429_QUOTA_EXCEEDED' },
      { outcome: 'failed', code: '503_UNAVAILABLE' },
      { outcome: 'failed', code: '400_INVALID_ARGUMENT' },
    ]);

    const offline = new FcmClient(credentials, (() =>
      Promise.reject(new TypeError('fetch failed'))) as typeof fetch);
    expect(
      await offline.send({ token: TOKEN, bookingId: BOOKING }, signal()),
    ).toEqual({ outcome: 'failed', code: 'auth_TypeError' });
  });

  it('xin access token loi thi lan sau xin lai', async () => {
    let fail = true;
    const http = vi.fn((url: string) => {
      if (url.includes('oauth2')) {
        if (fail) {
          fail = false;
          return Promise.resolve(json(400, { error: 'invalid_grant' }));
        }
        return Promise.resolve(
          json(200, { access_token: 'x', expires_in: 3600 }),
        );
      }
      return Promise.resolve(json(200, {}));
    }) as unknown as typeof fetch;
    const client = new FcmClient(credentials, http);
    expect(
      await client.send({ token: TOKEN, bookingId: BOOKING }, signal()),
    ).toEqual({ outcome: 'failed', code: 'auth_400' });
    expect(
      await client.send({ token: TOKEN, bookingId: BOOKING }, signal()),
    ).toEqual({ outcome: 'sent' });
  });
});

describe('buildMessage', () => {
  it('chi co loai va id don, khong co thong tin khach', () => {
    const message = buildMessage({ token: TOKEN, bookingId: BOOKING });
    expect(message.data).toEqual({ type: 'booking.new', bookingId: BOOKING });
    expect(message.notification).toEqual({
      title: 'Có đơn mới',
      body: 'Mở app Lễ tân để nhận đơn.',
    });
    expect(message.android).toMatchObject({
      priority: 'HIGH',
      collapse_key: BOOKING,
      notification: { channel_id: 'new_bookings', tag: BOOKING },
    });
  });
});
