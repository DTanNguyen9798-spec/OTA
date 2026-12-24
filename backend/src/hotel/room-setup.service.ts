import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { BookingService } from '../booking/booking.service.js';
import { overstayBlocksSql } from '../booking/overstay.js';
import { DatabaseService } from '../database/database.service.js';
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import type {
  CreateRoom,
  CreateRoomType,
  RoomCreated,
  RoomTypeCreated,
  UpdateRoom,
  UpdateRoomType,
} from './room-setup.js';

const conflict = (message: string, errorCode: string) =>
  new ConflictException({ statusCode: 409, message, errorCode });

const roomNeeded = () =>
  conflict(
    'Còn đơn hoặc chỗ đang giữ cần đến phòng này, hãy xử lý các đơn đó trước',
    'room_needed_for_bookings',
  );

/** Ràng buộc và trigger của database từ chối thì báo 409, lỗi khác giữ nguyên. */
function rethrow(error: unknown): never {
  if (error instanceof pg.DatabaseError) {
    if (error.constraint === 'room_types_hotel_id_code_key') {
      throw conflict('Mã hạng phòng đã có', 'room_type_code_taken');
    }
    if (error.constraint === 'rooms_hotel_id_code_key') {
      throw conflict(
        'Mã phòng đã có (kể cả phòng đang ngừng)',
        'room_code_taken',
      );
    }
    if (error.constraint === 'rooms_in_use') {
      throw conflict(
        'Phòng đang có khách hoặc đã xếp cho đơn, hãy chuyển phòng trước',
        'room_in_use',
      );
    }
    if (error.constraint === 'room_availability_capacity') throw roomNeeded();
  }
  throw error;
}

/**
 * Thêm hạng phòng và phòng, sửa tên hạng, ngừng và bật lại phòng cho khách sạn người đăng
 * nhập. Không nhận `hotelId` từ client; hạng, phòng của khách sạn khác trả 404. Chưa có sửa
 * mã hay đổi hạng của phòng.
 */
@Injectable()
export class RoomSetupService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly policy: StaffPolicy,
    private readonly bookings: BookingService,
  ) {}

  /** Đầu transaction: người vừa bị khoá, hạ quyền hay đăng xuất không làm nốt được. */
  private async authorize(tx: pg.ClientBase, actor: StaffUser): Promise<void> {
    if (!this.policy.manageRooms(await lockActor(tx, actor))) {
      throw new ForbiddenException('Không có quyền sửa hạng phòng và phòng');
    }
  }

  /** Hạng mới xếp cuối danh sách, chưa có phòng nên chưa bán được. */
  async createRoomType(
    actor: StaffUser,
    input: CreateRoomType,
  ): Promise<RoomTypeCreated> {
    try {
      return await this.db.transaction(async (tx) => {
        await this.authorize(tx, actor);
        // Hai người thêm hạng cùng lúc thì xếp hàng, không nhận trùng thứ tự.
        await tx.query('SELECT 1 FROM hotels WHERE id = $1 FOR NO KEY UPDATE', [
          actor.hotelId,
        ]);
        const { rows } = await tx.query<RoomTypeCreated>(
          `INSERT INTO room_types (hotel_id, code, name, sort_order)
           VALUES ($1, $2, $3, (
             SELECT COALESCE(max(sort_order), 0) + 1 FROM room_types WHERE hotel_id = $1
           ))
           RETURNING id, code, name, sort_order AS "sortOrder"`,
          [actor.hotelId, input.code, input.name],
        );
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: 'room_type.created',
          target: { type: 'room_type', id: rows[0].id },
          details: { code: input.code, name: input.name },
        });
        return rows[0];
      });
    } catch (error) {
      rethrow(error);
    }
  }

  /**
   * Đổi tên hiển thị của hạng. Không đụng phòng, giá, tồn phòng hay đơn đã có.
   * Tên không đổi thì không ghi, không có nhật ký.
   */
  updateRoomType(
    actor: StaffUser,
    roomTypeId: string,
    input: UpdateRoomType,
  ): Promise<RoomTypeCreated> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      // Khoá rồi mới lấy tên cũ, để nhật ký đúng khi hai người sửa cùng lúc.
      const { rows } = await tx.query<RoomTypeCreated>(
        `SELECT id, code, name, sort_order AS "sortOrder" FROM room_types
         WHERE id = $1 AND hotel_id = $2 FOR NO KEY UPDATE`,
        [roomTypeId, actor.hotelId],
      );
      const before = rows[0];
      if (!before) throw new NotFoundException('Không tìm thấy hạng phòng');
      if (before.name === input.name) return before;
      await tx.query(
        `UPDATE room_types SET name = $3 WHERE id = $1 AND hotel_id = $2`,
        [roomTypeId, actor.hotelId, input.name],
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'room_type.updated',
        target: { type: 'room_type', id: roomTypeId },
        details: { nameFrom: before.name, nameTo: input.name },
      });
      return { ...before, name: input.name };
    });
  }

  /**
   * Phòng mới bán được ngay. Trigger `rooms_refresh_totals` cộng phòng vào mọi block đã có
   * của `room_availability` trong cùng transaction; block chưa có thì đếm phòng lúc tạo.
   * Code không tự ghi tồn phòng.
   */
  async createRoom(actor: StaffUser, input: CreateRoom): Promise<RoomCreated> {
    try {
      return await this.db.transaction(async (tx) => {
        await this.authorize(tx, actor);
        // Khoá hạng trước như giữ chỗ và chuyển phòng, để xếp hàng với chúng.
        const { rowCount } = await tx.query(
          `SELECT 1 FROM room_types WHERE id = $1 AND hotel_id = $2 FOR NO KEY UPDATE`,
          [input.roomTypeId, actor.hotelId],
        );
        if (!rowCount) throw new NotFoundException('Không tìm thấy hạng phòng');
        const { rows } = await tx.query<RoomCreated>(
          `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3)
           RETURNING id, room_type_id AS "roomTypeId", code, is_active AS "isActive"`,
          [actor.hotelId, input.roomTypeId, input.code],
        );
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: 'room.created',
          target: { type: 'room', id: rows[0].id },
          details: { code: input.code, roomTypeId: input.roomTypeId },
        });
        return rows[0];
      });
    } catch (error) {
      rethrow(error);
    }
  }

  /**
   * Ngừng hoặc bật lại phòng. Không đổi gì thì trả nguyên, không ghi nhật ký.
   *
   * Ngừng thì database chặn hai việc: trigger `rooms_check_in_use` (phòng đang có khách hoặc
   * đã xếp cho lượt chưa kết thúc) và CHECK `room_availability_capacity` khi trigger
   * `rooms_refresh_totals` giảm tổng phòng ở các block tương lai. Phần database không thấy
   * (block đang chạy, khách quá giờ) do `assertRoomSpare` kiểm. Code không tự ghi tồn phòng.
   *
   * Thứ tự khoá: room_types -> rooms -> room_availability, như giữ chỗ và xếp phòng.
   */
  async updateRoom(
    actor: StaffUser,
    roomId: string,
    input: UpdateRoom,
  ): Promise<RoomCreated> {
    // Chỗ giữ đã hết 10 phút không được chặn việc ngừng phòng. Transaction riêng vì nó khoá
    // bookings trước room_types.
    if (!input.isActive) await this.bookings.releaseExpiredHolds(actor.hotelId);
    try {
      return await this.db.transaction(async (tx) => {
        await this.authorize(tx, actor);
        const { rowCount } = await tx.query(
          `SELECT 1 FROM room_types WHERE id = (
             SELECT room_type_id FROM rooms WHERE id = $1 AND hotel_id = $2
           ) FOR NO KEY UPDATE`,
          [roomId, actor.hotelId],
        );
        if (!rowCount) throw new NotFoundException('Không tìm thấy phòng');
        // Đọc sau khi đã có khoá hạng, để hai người bấm cùng lúc chỉ ghi một lần.
        const { rows } = await tx.query<RoomCreated>(
          `SELECT id, room_type_id AS "roomTypeId", code, is_active AS "isActive"
           FROM rooms WHERE id = $1 AND hotel_id = $2 FOR NO KEY UPDATE`,
          [roomId, actor.hotelId],
        );
        const before = rows[0];
        if (before.isActive === input.isActive) return before;
        await tx.query(
          'UPDATE rooms SET is_active = $3 WHERE id = $1 AND hotel_id = $2',
          [roomId, actor.hotelId, input.isActive],
        );
        if (!input.isActive) await this.assertRoomSpare(tx, before, actor);
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: input.isActive ? 'room.activated' : 'room.deactivated',
          target: { type: 'room', id: roomId },
          details: { code: before.code, roomTypeId: before.roomTypeId },
        });
        return { ...before, isActive: input.isActive };
      });
    } catch (error) {
      rethrow(error);
    }
  }

  /**
   * Gọi SAU khi đã ngừng phòng, cùng transaction: các phòng còn hoạt động của hạng phải đủ
   * cho mọi đơn, chỗ giữ, phòng chặn và khách quá giờ, ở mọi block từ block đang chạy.
   * Trigger không giảm tổng phòng của block đang chạy nên CHECK không bắt được block đó.
   * Phòng vừa ngừng có khách mới trả trong block thì bớt chính nó ra. Block chưa có dòng là
   * chưa có đơn nào; khách quá giờ ở đó luôn nằm trong phòng còn hoạt động.
   */
  private async assertRoomSpare(
    tx: pg.ClientBase,
    room: RoomCreated,
    actor: StaffUser,
  ): Promise<void> {
    const { rowCount } = await tx.query(
      `WITH overstay AS (${overstayBlocksSql('br.hotel_id = $3', '$4')})
       SELECT 1
       FROM room_availability a
       LEFT JOIN overstay o
         ON o.room_type_id = a.room_type_id AND o.block_start = a.block_start
       WHERE a.room_type_id = $1
         AND a.block_start >= date_bin('30 minutes', now(), 'epoch'::timestamptz)
         AND a.booked + a.held + a.blocked + COALESCE(o.n, 0)
           - (SELECT count(*) FROM room_block_usage u
              WHERE u.room_id = $2 AND u.room_type_id = $1 AND u.block_start = a.block_start)
           > (SELECT count(*) FROM rooms r WHERE r.room_type_id = $1 AND r.is_active)
       LIMIT 1`,
      [room.roomTypeId, room.id, actor.hotelId, this.bookings.overstayMinutes],
    );
    if (rowCount) throw roomNeeded();
  }
}
