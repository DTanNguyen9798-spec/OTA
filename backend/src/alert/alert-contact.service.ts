import { randomUUID } from 'node:crypto';
import {
  ConflictException,
  ForbiddenException,
  Inject,
  Injectable,
  NotFoundException,
  ServiceUnavailableException,
} from '@nestjs/common';
import type pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { FieldCrypto, FieldDecryptError } from '../crypto/field-crypto.js';
import { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import type { CreateAlertContact } from './alert-contact.schemas.js';
import { ALERT_CONFIG, type AlertConfig } from './alert.config.js';

/** Ngữ cảnh (AAD) của bản mã: chép bản mã sang dòng hay khách sạn khác thì không giải mã được. */
export const alertContactContext = (hotelId: string, contactId: string) =>
  `alert_contacts.phone:${hotelId}:${contactId}`;

/** Không bao giờ có số đầy đủ: chỉ 3 số cuối. */
export interface AlertContactView {
  id: string;
  label: string;
  last3: string;
  createdAt: Date;
}

export interface AlertContactList {
  contacts: AlertContactView[];
  maxContacts: number;
  /** false: máy chủ chưa có khoá mã hoá, chưa thêm số được. */
  encryptionAvailable: boolean;
}

const VIEW = `id, label, phone_last3 AS "last3", created_at AS "createdAt"`;

@Injectable()
export class AlertContactService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly crypto: FieldCrypto,
    /** `maxContacts`: số đang dùng tối đa mỗi khách sạn (Q8: quầy và một quản lý). */
    @Inject(ALERT_CONFIG) private readonly config: AlertConfig,
  ) {}

  private readonly policy = new StaffPolicy();

  /** Đầu transaction, trước mọi khoá khác: người vừa bị khoá, hạ quyền không làm nốt được. */
  private async authorize(tx: pg.ClientBase, actor: StaffUser): Promise<void> {
    if (!this.policy.manageAlertContacts(await lockActor(tx, actor))) {
      throw new ForbiddenException('Không có quyền sửa số nhận tin');
    }
  }

  async list(actor: StaffUser): Promise<AlertContactList> {
    const contacts = await this.db.query<AlertContactView>(
      `SELECT ${VIEW} FROM alert_contacts
       WHERE hotel_id = $1 AND is_active ORDER BY created_at, id`,
      [actor.hotelId],
    );
    return {
      contacts,
      maxContacts: this.config.maxContacts,
      encryptionAvailable: this.crypto.available,
    };
  }

  async create(
    actor: StaffUser,
    input: CreateAlertContact,
  ): Promise<AlertContactView> {
    if (!this.crypto.available) {
      throw new ServiceUnavailableException({
        statusCode: 503,
        message: 'Máy chủ chưa bật mã hoá, chưa thêm số nhận tin được',
        errorCode: 'field_encryption_unavailable',
      });
    }
    // Sinh id trước để gắn bản mã với đúng dòng này.
    const id = randomUUID();
    const sealed = this.crypto.encrypt(
      input.phone,
      alertContactContext(actor.hotelId, id),
    );
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      // Khoá dòng khách sạn để hai người thêm cùng lúc không vượt giới hạn. NO KEY UPDATE
      // không chặn các bảng khác ghi khoá ngoại tới hotels.
      await tx.query('SELECT 1 FROM hotels WHERE id = $1 FOR NO KEY UPDATE', [
        actor.hotelId,
      ]);
      // Dòng đang dùng luôn có bản mã (CHECK của database).
      const { rows: active } = await tx.query<{ id: string; sealed: string }>(
        `SELECT id, phone_encrypted AS sealed FROM alert_contacts
         WHERE hotel_id = $1 AND is_active`,
        [actor.hotelId],
      );
      // Bản mã ngẫu nhiên nên không so trong SQL được; tối đa vài số nên giải mã từng số mà so.
      // Lỗi không kèm số hay 3 số cuối.
      if (active.some((row) => this.holds(row, actor.hotelId, input.phone))) {
        throw new ConflictException({
          statusCode: 409,
          message: 'Số này đã có trong danh sách nhận tin',
          errorCode: 'alert_contact_duplicate',
        });
      }
      const max = this.config.maxContacts;
      if (active.length >= max) {
        throw new ConflictException({
          statusCode: 409,
          message: `Mỗi khách sạn tối đa ${max} số nhận tin, hãy xoá bớt trước`,
          errorCode: 'alert_contact_limit',
        });
      }
      const { rows } = await tx.query<AlertContactView>(
        `INSERT INTO alert_contacts
           (id, hotel_id, label, phone_encrypted, phone_last3, created_by)
         VALUES ($1, $2, $3, $4, $5, $6) RETURNING ${VIEW}`,
        [
          id,
          actor.hotelId,
          input.label,
          sealed,
          input.phone.slice(-3),
          actor.id,
        ],
      );
      // Không ghi số, kể cả 3 số cuối.
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'alert_contact.created',
        target: { type: 'alert_contact', id },
        details: { label: input.label },
      });
      return rows[0];
    });
  }

  /**
   * Dòng này có đúng số `phone` (đã chuẩn hoá) không. Bản mã không giải mã được (mất khoá cũ,
   * bị sửa) thì coi như khác số: worker cũng không gửi được tới dòng đó, nên thêm số mới không
   * làm nhắn trùng.
   */
  private holds(
    row: { id: string; sealed: string },
    hotelId: string,
    phone: string,
  ): boolean {
    try {
      return (
        this.crypto.decrypt(
          row.sealed,
          alertContactContext(hotelId, row.id),
        ) === phone
      );
    } catch (error) {
      if (error instanceof FieldDecryptError) return false;
      throw error;
    }
  }

  /** Xoá luôn bản mã. Xoá lại số đã xoá thì coi như xong, không ghi nhật ký lần hai. */
  async remove(actor: StaffUser, id: string): Promise<void> {
    await this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      const { rows } = await tx.query<{ isActive: boolean }>(
        `SELECT is_active AS "isActive" FROM alert_contacts
         WHERE id = $1 AND hotel_id = $2 FOR UPDATE`,
        [id, actor.hotelId],
      );
      if (!rows[0]) throw new NotFoundException('Không tìm thấy số nhận tin');
      if (!rows[0].isActive) return;
      await tx.query(
        `UPDATE alert_contacts SET is_active = false, phone_encrypted = NULL,
           removed_at = now(), removed_by = $2
         WHERE id = $1`,
        [id, actor.id],
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'alert_contact.removed',
        target: { type: 'alert_contact', id },
      });
    });
  }
}
