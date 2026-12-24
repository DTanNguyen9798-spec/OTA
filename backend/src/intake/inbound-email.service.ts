import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { lockPlatformActor } from '../platform/lock-platform-actor.js';
import { PlatformAuditService } from '../platform/platform-audit.service.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import { readGuestPrivacy } from '../privacy/guest-privacy.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  INBOUND_EMAIL_LIMIT,
  type InboundEmailRawView,
  type InboundEmailStatus,
  type InboundEmailView,
} from './inbound-email.js';
import { RAW_MAX_BYTES } from './mailbox-reader.js';
import { readableEmail } from './readable-email.js';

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

  /**
   * Thư gốc, chỉ Chủ của đúng khách sạn. Có tên, số điện thoại khách: nội dung chỉ nằm trong
   * phản hồi, không vào nhật ký, lỗi hay log. Khách sạn đang bật ẩn danh thì không cho xem.
   */
  async viewRaw(actor: StaffUser, id: string): Promise<InboundEmailRawView> {
    const { content, expiresAt } = await this.db.transaction(async (tx) => {
      const current = await lockActor(tx, actor);
      if (!this.policy.viewRawEmails(current)) {
        throw new ForbiddenException('Chỉ Chủ được đọc thư gốc');
      }
      // So bằng `=`: thư không rõ khách sạn (hotel_id null) không bao giờ khớp.
      const emails = await tx.query(
        'SELECT 1 FROM inbound_emails WHERE id = $1 AND hotel_id = $2',
        [id, actor.hotelId],
      );
      if (emails.rowCount === 0) {
        throw new NotFoundException('Không tìm thấy thư');
      }
      const privacy = await readGuestPrivacy(
        {
          query: async <T extends pg.QueryResultRow>(
            sql: string,
            params?: unknown[],
          ) => (await tx.query<T>(sql, params)).rows,
        },
        actor.hotelId,
      );
      if (privacy.hotelAnonymous) {
        throw new ConflictException({
          statusCode: 409,
          message:
            'Khách sạn đang bật ẩn danh khách nên không đọc được thư gốc. Tắt ẩn danh trong Cài đặt rồi mở lại.',
          errorCode: 'guest_anonymous',
        });
      }
      // Việc dọn chạy mỗi giờ: thư đã quá hạn mà chưa dọn cũng coi như không còn.
      const { rows } = await tx.query<{ content: Buffer; expiresAt: Date }>(
        `SELECT content, raw_expires_at AS "expiresAt" FROM inbound_email_raw
         WHERE email_id = $1 AND raw_expires_at > now()`,
        [id],
      );
      if (!rows[0]) {
        throw new NotFoundException({
          statusCode: 404,
          message: 'Thư gốc không còn (tự xoá sau 30 ngày) hoặc không được lưu',
          errorCode: 'raw_email_gone',
        });
      }
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'inbound_email.raw_viewed',
        target: { type: 'inbound_email', id },
      });
      return rows[0];
    });
    // Sau COMMIT: đã có nhật ký mới trả nội dung, và không giữ khoá trong lúc giải mã.
    return {
      id,
      content: readableEmail(content),
      truncated: content.length >= RAW_MAX_BYTES,
      expiresAt,
    };
  }

  handleUnmatched(actor: PlatformAdmin, id: string): Promise<InboundEmailView> {
    return this.db.transaction(async (tx) => {
      await lockPlatformActor(tx, actor);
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
