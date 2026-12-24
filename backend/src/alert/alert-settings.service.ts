import type pg from 'pg';
import {
  ForbiddenException,
  Inject,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import { ALERT_PROVIDER, type AlertProvider } from './alert-provider.js';
import {
  type AlertSettingsView,
  type UpdateAlertSettings,
  USED_TODAY_SQL,
} from './alert-settings.js';
import { ALERT_CONFIG, type AlertConfig } from './alert.config.js';

interface Row {
  enabledAt: Date | null;
  dailyLimit: number | null;
  timezone: string;
}

/**
 * Bật báo lại và hạn mức tin mỗi ngày của khách sạn người đăng nhập. Không nhận `hotelId`
 * từ client.
 *
 * Bật lên đặt `enabled_at = now()`: chỉ đơn bắt đầu chờ sau lúc bật mới được nhắn, nên không
 * nhắn muộn cho đơn cũ. Bật lại khi đang bật thì giữ nguyên mốc cũ. Tắt là `enabled_at = NULL`;
 * tin đã lập mà chưa gửi sẽ bị bỏ (`skipped`, `disabled`) ở bước gửi.
 */
@Injectable()
export class AlertSettingsService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    @Inject(ALERT_CONFIG) private readonly config: AlertConfig,
    @Inject(ALERT_PROVIDER) private readonly provider: AlertProvider | null,
  ) {}

  private readonly policy = new StaffPolicy();

  async get(actor: StaffUser): Promise<AlertSettingsView> {
    const [row] = await this.db.query<Row>(
      `SELECT s.enabled_at AS "enabledAt", s.daily_limit AS "dailyLimit", h.timezone
       FROM hotels h LEFT JOIN hotel_alert_settings s ON s.hotel_id = h.id
       WHERE h.id = $1`,
      [actor.hotelId],
    );
    if (!row) throw hotelMissing();
    const [{ used }] = await this.db.query<{ used: number }>(USED_TODAY_SQL, [
      actor.hotelId,
      row.timezone,
    ]);
    return this.view(row, used);
  }

  /** Chỉ ghi nhật ký khi có đổi thật, kèm giá trị cũ và mới của trường đổi. */
  update(
    actor: StaffUser,
    input: UpdateAlertSettings,
  ): Promise<AlertSettingsView> {
    return this.db.transaction(async (tx) => {
      // Khoá nhân viên trước mọi khoá khác, xem `lockActor`.
      if (!this.policy.manageAlertSettings(await lockActor(tx, actor))) {
        throw new ForbiddenException('Không có quyền sửa cài đặt báo lại');
      }
      // Sau nhân viên chỉ khoá đúng dòng này (worker khoá nó sau cùng), nên không deadlock với worker.
      // Thêm dòng trống trước để có dòng mà khoá; dòng trống cũng là tắt.
      await tx.query(
        `INSERT INTO hotel_alert_settings (hotel_id)
         SELECT id FROM hotels WHERE id = $1
         ON CONFLICT (hotel_id) DO NOTHING`,
        [actor.hotelId],
      );
      const { rows } = await tx.query<Row>(
        `SELECT s.enabled_at AS "enabledAt", s.daily_limit AS "dailyLimit", h.timezone
         FROM hotel_alert_settings s JOIN hotels h ON h.id = s.hotel_id
         WHERE s.hotel_id = $1 FOR UPDATE OF s`,
        [actor.hotelId],
      );
      if (!rows[0]) throw hotelMissing();
      const before = rows[0];
      const wasEnabled = before.enabledAt !== null;
      const details: Record<string, string | number | boolean | null> = {};
      let enabled = wasEnabled;
      let dailyLimit = before.dailyLimit;
      if (input.enabled !== undefined && input.enabled !== wasEnabled) {
        details.enabledFrom = wasEnabled;
        details.enabledTo = input.enabled;
        enabled = input.enabled;
      }
      if (input.dailyLimit !== undefined && input.dailyLimit !== dailyLimit) {
        details.dailyLimitFrom = dailyLimit;
        details.dailyLimitTo = input.dailyLimit;
        dailyLimit = input.dailyLimit;
      }
      let row = before;
      if (Object.keys(details).length > 0) {
        row = await this.write(tx, actor, enabled, dailyLimit, details);
      }
      const { rows: counted } = await tx.query<{ used: number }>(
        USED_TODAY_SQL,
        [actor.hotelId, row.timezone],
      );
      return this.view(row, counted[0].used);
    });
  }

  private async write(
    tx: pg.PoolClient,
    actor: StaffUser,
    enabled: boolean,
    dailyLimit: number | null,
    details: Record<string, string | number | boolean | null>,
  ): Promise<Row> {
    // Bật lại khi đang bật thì giữ mốc cũ; mốc mới do đồng hồ PostgreSQL đặt.
    const { rows } = await tx.query<Row>(
      `UPDATE hotel_alert_settings s
         SET enabled_at = CASE WHEN $2::boolean THEN coalesce(s.enabled_at, now()) END,
             daily_limit = $3
         FROM hotels h WHERE s.hotel_id = $1 AND h.id = s.hotel_id
         RETURNING s.enabled_at AS "enabledAt", s.daily_limit AS "dailyLimit", h.timezone`,
      [actor.hotelId, enabled, dailyLimit],
    );
    await this.audit.record(tx, {
      hotelId: actor.hotelId,
      actorId: actor.id,
      action: 'hotel.alert_settings_updated',
      target: { type: 'hotel', id: actor.hotelId },
      details,
    });
    return rows[0];
  }

  private view(row: Row, used: number): AlertSettingsView {
    const enabled = row.enabledAt !== null;
    const effective = row.dailyLimit ?? this.config.dailyLimit;
    return {
      enabled,
      enabledAt: row.enabledAt,
      dailyLimit: row.dailyLimit,
      defaultDailyLimit: this.config.dailyLimit,
      effectiveDailyLimit: effective,
      usedToday: used,
      limitReached: enabled && used >= effective,
      providerConfigured: this.provider !== null,
    };
  }
}

const hotelMissing = () => new NotFoundException('Không tìm thấy khách sạn');
