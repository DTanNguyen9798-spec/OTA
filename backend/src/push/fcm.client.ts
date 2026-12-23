import { createSign } from 'node:crypto';
import type { FcmCredentials } from './push.config.js';

export const PUSH_SENDER = Symbol('PushSender');

/**
 * Nội dung một thông báo. Chỉ có loại và id đơn: không tên, số điện thoại, biệt danh hay
 * hạng phòng của khách, vì thông báo hiện trên màn hình khoá và đi qua máy chủ Google.
 */
export interface PushMessage {
  token: string;
  bookingId: string;
}

export type PushResult =
  | { outcome: 'sent' }
  /** Token không còn dùng được (gỡ app, đổi máy): xoá khỏi database. */
  | { outcome: 'invalid_token'; code: string }
  | { outcome: 'failed'; code: string };

export interface PushSender {
  send(message: PushMessage, signal: AbortSignal): Promise<PushResult>;
}

/** Kênh thông báo Android, tạo trong MainActivity.kt của app Lễ tân. */
export const ANDROID_CHANNEL_ID = 'new_bookings';
const TOKEN_URL = 'https://oauth2.googleapis.com/token';
const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
/** Đơn cũ hơn chừng này thì máy đang tắt khỏi phải nhận lúc mở lại. */
const TTL_SECONDS = 600;

/**
 * Gửi qua FCM HTTP v1, tự ký JWT bằng khoá tài khoản dịch vụ (không cần thư viện firebase-admin).
 * Không ghi log: nơi gọi chỉ ghi `code`.
 */
export class FcmClient implements PushSender {
  private accessToken?: Promise<{ value: string; expiresAt: number }>;

  constructor(
    private readonly credentials: FcmCredentials,
    private readonly http: typeof fetch = fetch,
    private readonly now: () => number = Date.now,
  ) {}

  async send(message: PushMessage, signal: AbortSignal): Promise<PushResult> {
    let token: string;
    try {
      token = await this.getAccessToken(signal);
    } catch (error) {
      return { outcome: 'failed', code: `auth_${errorName(error)}` };
    }
    let response: Response;
    try {
      response = await this.http(
        `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(this.credentials.projectId)}/messages:send`,
        {
          method: 'POST',
          headers: {
            authorization: `Bearer ${token}`,
            'content-type': 'application/json',
          },
          body: JSON.stringify({ message: buildMessage(message) }),
          signal,
        },
      );
    } catch (error) {
      return { outcome: 'failed', code: `network_${errorName(error)}` };
    }
    if (response.ok) return { outcome: 'sent' };
    if (response.status === 401) this.accessToken = undefined;
    const code = await fcmErrorCode(response);
    return isInvalidToken(response.status, code)
      ? { outcome: 'invalid_token', code: code.name }
      : { outcome: 'failed', code: `${response.status}_${code.name}` };
  }

  /** Dùng lại access token tới gần hết hạn; nhiều lần gửi cùng lúc chỉ xin một lần. */
  private async getAccessToken(signal: AbortSignal): Promise<string> {
    const cached = this.accessToken;
    if (cached) {
      try {
        const token = await cached;
        if (token.expiresAt - 60_000 > this.now()) return token.value;
      } catch {
        // Lần xin trước lỗi: xin lại.
      }
      if (this.accessToken === cached) this.accessToken = undefined;
    }
    // Lượt xin dùng hạn của người gọi: người đã hết hạn không được mở lượt cho đơn khác chờ theo.
    signal.throwIfAborted();
    this.accessToken ??= this.requestAccessToken(signal);
    return (await this.accessToken).value;
  }

  private async requestAccessToken(
    signal: AbortSignal,
  ): Promise<{ value: string; expiresAt: number }> {
    const issuedAt = Math.floor(this.now() / 1000);
    const assertion = signJwt(
      {
        iss: this.credentials.clientEmail,
        scope: SCOPE,
        aud: TOKEN_URL,
        iat: issuedAt,
        exp: issuedAt + 3600,
      },
      this.credentials.privateKey,
    );
    const response = await this.http(TOKEN_URL, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
        assertion,
      }).toString(),
      signal,
    });
    if (!response.ok) throw new FcmAuthError(response.status);
    const body = (await response.json()) as {
      access_token?: unknown;
      expires_in?: unknown;
    };
    if (typeof body.access_token !== 'string') throw new FcmAuthError(0);
    const seconds =
      typeof body.expires_in === 'number' ? body.expires_in : 3600;
    return { value: body.access_token, expiresAt: this.now() + seconds * 1000 };
  }
}

export function buildMessage({ token, bookingId }: PushMessage) {
  return {
    token,
    // App đọc `data` khi lễ tân bấm vào thông báo để mở tab đơn.
    data: { type: 'booking.new', bookingId },
    notification: { title: 'Có đơn mới', body: 'Mở app Lễ tân để nhận đơn.' },
    android: {
      priority: 'HIGH',
      ttl: `${TTL_SECONDS}s`,
      // Gửi trùng (outbox gửi lại) thì thông báo sau đè thông báo trước, không hiện hai cái.
      collapse_key: bookingId,
      notification: { channel_id: ANDROID_CHANNEL_ID, tag: bookingId },
    },
    apns: {
      headers: {
        'apns-priority': '10',
        'apns-collapse-id': bookingId.slice(0, 64),
      },
      payload: { aps: { sound: 'default' } },
    },
  };
}

class FcmAuthError extends Error {
  override name = 'FcmAuthError';
  constructor(readonly status: number) {
    super(`FCM auth ${status}`);
  }
}

interface FcmErrorCode {
  /** Mã FCM (`UNREGISTERED`...) hoặc trạng thái Google (`INVALID_ARGUMENT`...). */
  name: string;
  /** Lỗi có nói tới token của máy không. */
  aboutToken: boolean;
}

async function fcmErrorCode(response: Response): Promise<FcmErrorCode> {
  try {
    const body = (await response.json()) as {
      error?: {
        status?: string;
        message?: string;
        details?: { errorCode?: string }[];
      };
    };
    const fcm = body.error?.details?.find((d) => d.errorCode)?.errorCode;
    return {
      name: fcm ?? body.error?.status ?? 'unknown',
      aboutToken: /registration token/i.test(body.error?.message ?? ''),
    };
  } catch {
    return { name: 'unknown', aboutToken: false };
  }
}

/**
 * Chỉ xoá token khi FCM nói rõ token hỏng. `INVALID_ARGUMENT` còn có thể do nội dung tin, nên
 * phải kèm lời báo về token, kẻo một lỗi ở máy chủ xoá sạch token của mọi máy.
 * `SENDER_ID_MISMATCH` cũng không xoá: thường do máy chủ đặt nhầm khoá của dự án Firebase
 * khác, đặt lại đúng khoá là gửi được tiếp. Token cũ thật thì bị dọn khi phiên hết hạn.
 */
function isInvalidToken(status: number, code: FcmErrorCode): boolean {
  if (code.name === 'UNREGISTERED') return true;
  return status === 400 && code.name === 'INVALID_ARGUMENT' && code.aboutToken;
}

function signJwt(claims: object, privateKey: string): string {
  const encode = (part: object) =>
    Buffer.from(JSON.stringify(part)).toString('base64url');
  const unsigned = `${encode({ alg: 'RS256', typ: 'JWT' })}.${encode(claims)}`;
  const signature = createSign('RSA-SHA256')
    .update(unsigned)
    .sign(privateKey)
    .toString('base64url');
  return `${unsigned}.${signature}`;
}

const errorName = (error: unknown) =>
  error instanceof FcmAuthError
    ? String(error.status)
    : error instanceof Error
      ? error.name
      : 'unknown';
