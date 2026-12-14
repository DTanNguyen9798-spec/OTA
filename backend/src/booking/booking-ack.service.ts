import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import type { BookingActor, BookingStatus } from './booking.service.js';

/** Nhân viên khách sạn, không phải khách. */
export interface AckStaff {
  id: string;
  displayName: string;
}

export interface Acknowledgement {
  bookingId: string;
  acknowledgedAt: Date;
  acknowledgedBy: AckStaff;
}

/**
 * Lễ tân "đã nhận đơn": một nhân viên đã thấy đơn. Không đổi hiệu lực của đơn.
 * Trigger trong PostgreSQL mở dòng chờ, đóng khi huỷ và ghi sự kiện outbox.
 */
@Injectable()
export class BookingAckService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  /** Người bấm sau vẫn thành công, và nhận lại tên người đã nhận trước. */
  async acknowledge(
    actor: BookingActor,
    bookingId: string,
  ): Promise<Acknowledgement> {
    return this.db.transaction(async (tx) => {
      const { rows } = await tx.query<{ status: BookingStatus }>(
        'SELECT status FROM bookings WHERE id = $1 AND hotel_id = $2 FOR UPDATE',
        [bookingId, actor.hotelId],
      );
      if (rows.length === 0) {
        throw new NotFoundException('Không tìm thấy booking');
      }
      const { status } = rows[0];
      if (status === 'held') {
        throw new ConflictException('Booking chưa được xác nhận');
      }
      if (status !== 'confirmed') {
        throw new ConflictException('Booking đã huỷ hoặc hết hạn giữ chỗ');
      }
      await this.markAcknowledged(tx, actor, bookingId, 'button');
      const { rows: acks } = await tx.query<{
        at: Date;
        staffId: string;
        displayName: string;
      }>(
        `SELECT k.acknowledged_at AS at, s.id AS "staffId", s.display_name AS "displayName"
         FROM booking_acks k JOIN staff s ON s.id = k.acknowledged_by
         WHERE k.booking_id = $1`,
        [bookingId],
      );
      if (acks.length === 0) {
        throw new ConflictException('Đơn này không cần bấm nhận');
      }
      const { at, staffId, displayName } = acks[0];
      return {
        bookingId,
        acknowledgedAt: at,
        acknowledgedBy: { id: staffId, displayName },
      };
    });
  }

  /**
   * Không làm gì nếu đơn không chờ nhận. Nơi gọi PHẢI đang khoá dòng `bookings` của đơn,
   * nếu không sẽ deadlock với huỷ đơn.
   */
  async markAcknowledged(
    tx: pg.PoolClient,
    actor: BookingActor,
    bookingId: string,
    via: 'button' | 'room_assigned' | 'checked_in' | 'no_show',
  ): Promise<void> {
    const { rows } = await tx.query<{ waitedSeconds: number }>(
      `UPDATE booking_acks
       SET status = 'acknowledged', acknowledged_at = clock_timestamp(), acknowledged_by = $2
       WHERE booking_id = $1 AND status = 'waiting'
       RETURNING round(extract(epoch FROM acknowledged_at - waiting_since))::int
         AS "waitedSeconds"`,
      [bookingId, actor.staffId],
    );
    if (rows.length === 0) return;
    await this.audit.record(tx, {
      hotelId: actor.hotelId,
      actorId: actor.staffId,
      action: 'booking.acknowledged',
      target: { type: 'booking', id: bookingId },
      details: { waitedSeconds: rows[0].waitedSeconds, via },
    });
  }
}
