import { Inject, Injectable } from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import {
  INTAKE_ACCOUNT,
  INTAKE_MISCONFIGURED,
  type IntakeAccount,
  mailboxKey,
} from './intake.config.js';

// Mỗi phút đọc một lần. Bỏ qua một thư không đọc được mất khoảng 5 phút không có lượt nào
// thành công (3 lần đọc riêng), nên phải dài hơn mức đó để không báo nhầm.
const STUCK_AFTER_MINUTES = 10;

export interface MailboxStatus {
  /** Quá lâu không có lượt đọc nào thành công. Chưa cấu hình hộp thư thì luôn false. */
  stuck: boolean;
  /** Lượt đọc thành công gần nhất, kể cả khi hộp không có thư mới. null = chưa có lượt nào. */
  lastReadAt: Date | null;
  /** Cấu hình hộp thư điền dở hoặc sai nên không đọc. Không trả giá trị hay lý do. */
  misconfigured: boolean;
}

/** Tình trạng đọc hộp thư cho quản trị hệ thống. Không trả địa chỉ hộp thư. */
@Injectable()
export class MailboxStatusService {
  constructor(
    private readonly db: DatabaseService,
    @Inject(INTAKE_ACCOUNT) private readonly account: IntakeAccount | null,
    @Inject(INTAKE_MISCONFIGURED) private readonly misconfigured: boolean,
  ) {}

  async status(): Promise<MailboxStatus> {
    const { misconfigured } = this;
    const unknown = { stuck: false, lastReadAt: null, misconfigured };
    if (!this.account) return unknown;
    // Chỉ xét hộp đang dùng: dòng của tài khoản cũ đứng yên mãi. `updated_at` đổi ở mọi lượt
    // đọc xong; chưa đọc được lần nào (`uid_validity` NULL) thì nó là lúc thử lần đầu.
    const rows = await this.db.query<Omit<MailboxStatus, 'misconfigured'>>(
      `SELECT updated_at < now() - make_interval(mins => $2) AS stuck,
              CASE WHEN uid_validity IS NOT NULL THEN updated_at END AS "lastReadAt"
       FROM inbound_mailboxes WHERE account_key = $1`,
      [mailboxKey(this.account.user), STUCK_AFTER_MINUTES],
    );
    return rows[0] ? { ...rows[0], misconfigured } : unknown;
  }
}
