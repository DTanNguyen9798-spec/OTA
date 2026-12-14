/**
 * Cấu hình báo lại khi đơn chờ nhận quá 60 giây. Số liệu nghiệp vụ (Q8) đọc từ biến môi
 * trường; giá trị sai thì dùng mặc định và báo trong `problems`, máy chủ vẫn chạy.
 * 60 giây nằm trong trigger `bookings_open_ack` (đồng hồ PostgreSQL), không ở đây.
 */
export const ALERT_CONFIG = Symbol('AlertConfig');

export const ALERT_PROVIDERS = ['none', 'fake'] as const;
export type AlertProviderName = (typeof ALERT_PROVIDERS)[number];

export interface AlertConfig {
  /** `ALERT_PROVIDER`, mặc định `none`: không chạy worker, không gửi gì. */
  provider: AlertProviderName;
  /** `ALERT_MAX_CONTACTS`: số nhận tin đang dùng tối đa mỗi khách sạn (Q8: 2). */
  maxContacts: number;
  /** `ALERT_DAILY_LIMIT`: số tin tối đa mỗi khách sạn mỗi ngày (Q8: 20). Cột
   * `hotel_alert_settings.daily_limit` ghi đè cho từng khách sạn. */
  dailyLimit: number;
  /** Bao lâu quét một lần. */
  pollMs: number;
  /** Hạn chờ nhà cung cấp trả lời, quá hạn là `unknown`. */
  sendTimeoutMs: number;
  /** Số lần thử lại khi bị từ chối tạm thời (chắc chắn chưa gửi). */
  maxRetries: number;
  retryDelaySeconds: number;
  /** `sending` lâu hơn chừng này nghĩa là worker đã chết: thành `unknown`. Phải dài hơn
   * `sendTimeoutMs`, nếu không tin đang gửi bình thường bị tính là mất. */
  lostAfterSeconds: number;
  batchSize: number;
  /** Số tin gửi song song tối đa trong một tiến trình. */
  sendConcurrency: number;
  /** Bước chuẩn bị một tin lỗi chừng này lần thì `failed` (chưa gửi). */
  maxPrepareFailures: number;
}

export const DEFAULT_ALERT_CONFIG: AlertConfig = {
  provider: 'none',
  maxContacts: 2,
  dailyLimit: 20,
  pollMs: 5_000,
  sendTimeoutMs: 5_000,
  maxRetries: 3,
  retryDelaySeconds: 5,
  lostAfterSeconds: 30,
  batchSize: 20,
  sendConcurrency: 4,
  maxPrepareFailures: 5,
};

export function readAlertConfig(env: NodeJS.ProcessEnv = process.env): {
  config: AlertConfig;
  problems: string[];
} {
  const problems: string[] = [];
  const config = { ...DEFAULT_ALERT_CONFIG };

  const provider = env.ALERT_PROVIDER?.trim();
  if (provider) {
    if (provider === 'fake' && env.NODE_ENV === 'production') {
      // fake nuốt tin: ở bản thật thì quầy tưởng có báo lại mà không ai nhận được.
      problems.push(
        'ALERT_PROVIDER=fake khong dung khi NODE_ENV=production: tat bao lai',
      );
    } else if ((ALERT_PROVIDERS as readonly string[]).includes(provider)) {
      config.provider = provider as AlertProviderName;
    } else {
      // Không đoán: tên lạ thì tắt hẳn, không gửi nhầm qua đâu cả.
      problems.push(
        `ALERT_PROVIDER khong ho tro, chi nhan ${ALERT_PROVIDERS.join(', ')}: tat bao lai`,
      );
    }
  }
  const int = (name: string, fallback: number, min: number, max: number) => {
    const raw = env[name]?.trim();
    if (!raw) return fallback;
    const value = Number(raw);
    if (!Number.isInteger(value) || value < min || value > max) {
      problems.push(`${name} phai la so nguyen tu ${min} den ${max}`);
      return fallback;
    }
    return value;
  };
  config.maxContacts = int('ALERT_MAX_CONTACTS', config.maxContacts, 0, 10);
  config.dailyLimit = int('ALERT_DAILY_LIMIT', config.dailyLimit, 0, 1000);
  return { config, problems };
}
