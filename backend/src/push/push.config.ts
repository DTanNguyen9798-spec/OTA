import { readFileSync } from 'node:fs';
import { z } from 'zod';

/** Biến môi trường trỏ tới file khoá tài khoản dịch vụ Firebase (JSON). Xem docs/huong-dan-firebase.md. */
export const FCM_SERVICE_ACCOUNT_ENV = 'FCM_SERVICE_ACCOUNT_FILE';

export interface FcmCredentials {
  projectId: string;
  clientEmail: string;
  privateKey: string;
}

const serviceAccountSchema = z.object({
  type: z.literal('service_account'),
  project_id: z.string().min(1),
  client_email: z.email(),
  private_key: z.string().includes('PRIVATE KEY'),
});

/**
 * Đọc khoá FCM. Không cấu hình hoặc file hỏng thì trả `null` (tắt báo đơn qua FCM, máy chủ vẫn
 * chạy) và lý do trong `problem`. Lý do không chứa nội dung file.
 */
export function readFcmCredentials(
  env: NodeJS.ProcessEnv = process.env,
  read: (path: string) => string = (path) => readFileSync(path, 'utf8'),
): { credentials: FcmCredentials | null; problem?: string } {
  const path = env[FCM_SERVICE_ACCOUNT_ENV]?.trim();
  if (!path) {
    return {
      credentials: null,
      problem: `Tat bao don qua FCM: chua dat ${FCM_SERVICE_ACCOUNT_ENV}`,
    };
  }
  let text: string;
  try {
    text = read(path);
  } catch {
    return {
      credentials: null,
      problem: `Tat bao don qua FCM: khong doc duoc file ${FCM_SERVICE_ACCOUNT_ENV}`,
    };
  }
  let json: unknown;
  try {
    json = JSON.parse(text);
  } catch {
    json = null;
  }
  const parsed = serviceAccountSchema.safeParse(json);
  if (!parsed.success) {
    return {
      credentials: null,
      problem: `Tat bao don qua FCM: file ${FCM_SERVICE_ACCOUNT_ENV} khong phai khoa tai khoan dich vu Firebase`,
    };
  }
  return {
    credentials: {
      projectId: parsed.data.project_id,
      clientEmail: parsed.data.client_email,
      privateKey: parsed.data.private_key,
    },
  };
}
