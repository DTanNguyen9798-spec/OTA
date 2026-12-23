import {
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { PlatformAuditService } from '../platform/platform-audit.service.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  INBOUND_EMAIL_LIMIT,
  type InboundEmailStatus,
  type InboundEmailView,
} from './inbound-email.js';

const COLUMNS = `id, received_at AS "receivedAt", sender, message_id AS "messageId",
  status, reason, handled_at AS "handledAt"`;

/**
 * Hàng "Cần xem tay". Khách sạn chỉ thấy thư của mình; thư không nhận ra khách sạn chỉ quản
 * trị hệ thống thấy. Đánh dấu đã xử lý chỉ đóng thư, không tạo hay sửa đơn nào.
 */
@Injectable()
export class InboundEmailService {
  private readonly policy = new StaffPolicy();

  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly platformAudit: PlatformAuditService,
  ) {}

  /** `hotelId` null = thư không nhận ra khách sạn. */
  async list(
    hotelId: string | null,
    status: InboundEmailStatus,
  ): Promise<{ items: InboundEmailView[]; truncated: boolean }> {
    // Luôn mới trước. Chờ xem mà xếp cũ trước thì hơn INBOUND_EMAIL_LIMIT thư rác (ai biết địa
    // chỉ hộp đều gửi được) đẩy đơn mới ra khỏi danh sách.
    const order =
      status === 'handled' ? 'handled_at DESC, id' : 'received_at DESC, id';
    const rows = await this.db.query<InboundEmailView>(
      `SELECT ${COLUMNS} FROM inbound_emails
       WHERE ${hotelId === null ? 'hotel_id IS NULL AND $1::uuid IS NULL' : 'hotel_id = $1'}
         AND status = $2
       ORDER BY ${order} LIMIT ${INBOUND_EMAIL_LIMIT + 1}`,
      [hotelId, status],
    );
    return {
      items: rows.slice(0, INBOUND_EMAIL_LIMIT),
      truncated: rows.length > INBOUND_EMAIL_LIMIT,
    };
  }

  /** Đã xử lý rồi thì trả lại như cũ, không ghi nhật ký lần hai. */
  handleForHotel(actor: StaffUser, id: string): Promise<InboundEmailView> {
    return this.db.transaction(async (tx) => {
      // Người vừa bị thu quyền không làm nốt được.
      const current = await lockActor(tx, actor);
      if (!this.policy.approveChannelBookings(current)) {
        throw new ForbiddenException('Không có quyền xử lý thư của kênh');
      }
      const email = await this.lock(tx, id, actor.hotelId);
      if (email.status === 'handled') return email;
      const handled = await this.close(tx, id, 'handled_by_staff', actor.id);
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'inbound_email.handled',
        target: { type: 'inbound_email', id },
        details: { reason: email.reason },
      });
      return handled;
    });
  }

  handleUnmatched(actor: PlatformAdmin, id: string): Promise<InboundEmailView> {
    return this.db.transaction(async (tx) => {
      const email = await this.lock(tx, id, null);
      if (email.status === 'handled') return email;
      const handled = await this.close(tx, id, 'handled_by_admin', actor.id);
      await this.platformAudit.record(tx, {
        actorId: actor.id,
        action: 'inbound_email.handled',
        target: { type: 'inbound_email', id },
        details: { reason: email.reason },
      });
      return handled;
    });
  }

  private async lock(
    tx: pg.ClientBase,
    id: string,
    hotelId: string | null,
  ): Promise<InboundEmailView> {
    const { rows } = await tx.query<InboundEmailView>(
      `SELECT ${COLUMNS} FROM inbound_emails
       WHERE id = $1 AND hotel_id IS NOT DISTINCT FROM $2::uuid FOR UPDATE`,
      [id, hotelId],
    );
    if (!rows[0]) throw new NotFoundException('Không tìm thấy thư');
    return rows[0];
  }

  private async close(
    tx: pg.ClientBase,
    id: string,
    column: 'handled_by_staff' | 'handled_by_admin',
    actorId: string,
  ): Promise<InboundEmailView> {
    const { rows } = await tx.query<InboundEmailView>(
      `UPDATE inbound_emails SET status = 'handled', handled_at = now(), ${column} = $2
       WHERE id = $1 RETURNING ${COLUMNS}`,
      [id, actorId],
    );
    return rows[0];
  }
}
