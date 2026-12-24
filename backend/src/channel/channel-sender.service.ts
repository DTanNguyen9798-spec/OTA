import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { DatabaseService } from '../database/database.service.js';
import { lockPlatformActor } from '../platform/lock-platform-actor.js';
import { PlatformAuditService } from '../platform/platform-audit.service.js';
import type { PlatformAdmin } from '../platform/platform.types.js';
import type {
  CreateChannelSender,
  UpdateChannelSender,
} from './channel-sender.schemas.js';

export interface ChannelSenderView {
  id: string;
  channelCode: string;
  channelName: string;
  address: string;
  dkimDomain: string;
  isActive: boolean;
  createdAt: Date;
  updatedAt: Date;
}

const SELECT = `SELECT s.id, s.channel_code AS "channelCode", c.name AS "channelName",
    s.address, s.dkim_domain AS "dkimDomain", s.is_active AS "isActive",
    s.created_at AS "createdAt", s.updated_at AS "updatedAt"
  FROM channel_senders s
  JOIN channels c ON c.code = s.channel_code`;

/** App Khách và khách tại quầy: đơn không bao giờ về qua email. */
const SYSTEM_CHANNELS = ['direct', 'walk_in'];

/**
 * Địa chỉ email mà kênh dùng để gửi booking (`channel_senders`,
 * docs/thiet-ke-nhan-don-email.md mục 3 và 4). Mới chỉ khai và xem: chưa dùng để lọc thư.
 * Chỉ quản trị toàn hệ thống sửa, ghi `platform_audit_log`.
 */
@Injectable()
export class ChannelSenderService {
  constructor(
    private readonly db: DatabaseService,
    private readonly platformAudit: PlatformAuditService,
  ) {}

  /** Theo tên kênh; trong một kênh thì dòng đang bật trước. */
  list(): Promise<ChannelSenderView[]> {
    return this.db.query<ChannelSenderView>(
      `${SELECT} ORDER BY lower(c.name), s.channel_code, s.is_active DESC, s.address`,
    );
  }

  create(
    actor: PlatformAdmin,
    input: CreateChannelSender,
  ): Promise<ChannelSenderView> {
    if (SYSTEM_CHANNELS.includes(input.channelCode)) {
      throw new BadRequestException(
        'Kênh app Khách và kênh tại quầy không nhận đơn qua email',
      );
    }
    return this.db.transaction(async (tx) => {
      await lockPlatformActor(tx, actor);
      const id = await this.insert(tx, input);
      await this.platformAudit.record(tx, {
        actorId: actor.id,
        action: 'channel_sender.created',
        target: { type: 'channel', id: input.channelCode },
        details: { address: input.address, dkimDomain: input.dkimDomain },
      });
      return this.find(tx, id);
    });
  }

  /** Chỉ ghi khi có giá trị đổi thật, nhật ký kèm giá trị cũ và mới. */
  update(
    actor: PlatformAdmin,
    id: string,
    input: UpdateChannelSender,
  ): Promise<ChannelSenderView> {
    return this.db.transaction(async (tx) => {
      await lockPlatformActor(tx, actor);
      // Khoá trước, đọc sau: hai người sửa cùng lúc thì nhật ký vẫn ghi đúng giá trị cũ.
      const locked = await tx.query(
        'SELECT 1 FROM channel_senders WHERE id = $1 FOR UPDATE',
        [id],
      );
      if (locked.rowCount === 0) {
        throw new NotFoundException('Không tìm thấy địa chỉ người gửi');
      }
      const before = await this.find(tx, id);
      const details: Record<string, string | boolean> = {};
      for (const key of ['dkimDomain', 'isActive'] as const) {
        const value = input[key];
        if (value !== undefined && value !== before[key]) {
          details[`${key}From`] = before[key];
          details[`${key}To`] = value;
        }
      }
      if (Object.keys(details).length === 0) return before;
      // Dòng khai từ trước khi `create` chặn: chỉ còn tắt được.
      if (
        SYSTEM_CHANNELS.includes(before.channelCode) &&
        ('dkimDomainTo' in details || details.isActiveTo === true)
      ) {
        throw new BadRequestException(
          'Kênh app Khách và kênh tại quầy không nhận đơn qua email, chỉ tắt được dòng này',
        );
      }
      await tx.query(
        `UPDATE channel_senders SET dkim_domain = COALESCE($2, dkim_domain),
           is_active = COALESCE($3, is_active)
         WHERE id = $1`,
        [id, input.dkimDomain ?? null, input.isActive ?? null],
      );
      await this.platformAudit.record(tx, {
        actorId: actor.id,
        action: 'channel_sender.updated',
        target: { type: 'channel', id: before.channelCode },
        details: { address: before.address, ...details },
      });
      return this.find(tx, id);
    });
  }

  private async insert(
    tx: pg.ClientBase,
    input: CreateChannelSender,
  ): Promise<string> {
    try {
      const { rows } = await tx.query<{ id: string }>(
        `INSERT INTO channel_senders (channel_code, address, dkim_domain)
         VALUES ($1, $2, $3) RETURNING id`,
        [input.channelCode, input.address, input.dkimDomain],
      );
      return rows[0].id;
    } catch (error) {
      if (!(error instanceof pg.DatabaseError)) throw error;
      if (error.constraint === 'channel_senders_address_key') {
        throw new ConflictException(
          {
            statusCode: 409,
            message: 'Địa chỉ này của kênh đã khai, hãy sửa dòng đang có',
            errorCode: 'sender_taken',
          },
          { cause: error },
        );
      }
      if (error.constraint === 'channel_senders_channel_code_fkey') {
        throw new NotFoundException('Không tìm thấy kênh');
      }
      throw error;
    }
  }

  private async find(tx: pg.ClientBase, id: string) {
    const { rows } = await tx.query<ChannelSenderView>(
      `${SELECT} WHERE s.id = $1`,
      [id],
    );
    return rows[0];
  }
}
