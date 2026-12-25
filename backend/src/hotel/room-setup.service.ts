import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import pg from 'pg';
import { type AuditAction, AuditService } from '../audit/audit.service.js';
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

const roomHasStays = () =>
  conflict(
    'Phòng đã có lượt ở nên không đổi hạng được (giữ đúng số liệu cũ và tồn phòng); có thể ngừng phòng này và thêm phòng mới ở hạng kia',
    'room_has_stays',
  );

const roomLocked = () =>
  conflict(
    'Phòng đang khoá bán app, hãy mở khoá trước khi đổi hạng',
    'room_locked',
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
    if (error.constraint === 'rooms_type_has_stays') throw roomHasStays();
    if (error.constraint === 'rooms_type_locked') throw roomLocked();
  }
  throw error;
}

/**
 * Thêm hạng phòng và phòng, sửa tên hạng, ngừng và bật lại phòng cho khách sạn người đăng
 * nhập; sửa mã và đổi hạng của phòng. Không nhận `hotelId` từ client; hạng, phòng của khách
 * sạn khác trả 404.
 */
@Injectable()
export class RoomSetupService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly policy: StaffPolicy,
    private readonly bookings: BookingService,
  ) {}

  /** Đầu transaction: người vừa bị khoá, hạ quyền không làm nốt được. */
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
           RETURNING id, code, name, sort_order AS "sortOrder", description, amenities`,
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
   * Sửa tên hiển thị, mô tả, tiện ích của hạng; trường không gửi giữ nguyên. Không đụng phòng,
   * giá, tồn phòng hay đơn đã có. Không đổi gì thì không ghi, không có nhật ký. Có
   * `expected` mà mô tả, tiện ích đã khác thì 409 `room_type_info_changed`.
   */
  updateRoomType(
    actor: StaffUser,
    roomTypeId: string,
    input: UpdateRoomType,
  ): Promise<RoomTypeCreated> {
    return this.db.transaction(async (tx) => {
      await this.authorize(tx, actor);
      // Khoá rồi mới lấy giá trị cũ, để nhật ký đúng khi hai người sửa cùng lúc.
      const { rows } = await tx.query<RoomTypeCreated>(
        `SELECT id, code, name, sort_order AS "sortOrder", description, amenities
         FROM room_types WHERE id = $1 AND hotel_id = $2 FOR NO KEY UPDATE`,
        [roomTypeId, actor.hotelId],
      );
      const before = rows[0];
      if (!before) throw new NotFoundException('Không tìm thấy hạng phòng');
      const after: RoomTypeCreated = {
        ...before,
        name: input.name ?? before.name,
        description: input.description ?? before.description,
        amenities: input.amenities ?? before.amenities,
      };
      const details: Record<string, string> = {};
      if (after.name !== before.name) {
        details.nameFrom = before.name;
        details.nameTo = after.name;
      }
      if (after.description !== before.description) {
        details.descriptionFrom = before.description;
        details.descriptionTo = after.description;
      }
      if (
        JSON.stringify(after.amenities) !== JSON.stringify(before.amenities)
      ) {
        details.amenitiesFrom = before.amenities.join(', ');
        details.amenitiesTo = after.amenities.join(', ');
      }
      // Đã giống nội dung muốn lưu thì coi như xong, để gửi lại sau lỗi mạng không bị 409.
      if (Object.keys(details).length === 0) return before;
      const { expected } = input;
      if (
        expected !== undefined &&
        (expected.description !== before.description ||
          JSON.stringify(expected.amenities) !==
            JSON.stringify(before.amenities))
      ) {
        throw conflict(
          'Mô tả hoặc tiện ích vừa được sửa từ nơi khác. Xem nội dung mới rồi nhập lại',
          'room_type_info_changed',
        );
      }
      await tx.query(
        `UPDATE room_types SET name = $3, description = $4, amenities = $5
         WHERE id = $1 AND hotel_id = $2`,
        [
          roomTypeId,
          actor.hotelId,
          after.name,
          after.description,
          after.amenities,
        ],
      );
      await this.audit.record(tx, {
        hotelId: actor.hotelId,
        actorId: actor.id,
        action: 'room_type.updated',
        target: { type: 'room_type', id: roomTypeId },
        details,
      });
      return after;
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
   * Ngừng hoặc bật lại, sửa mã, đổi hạng của phòng; gửi một hoặc nhiều trường. Không đổi gì
   * thì trả nguyên, không ghi nhật ký.
   *
   * Ngừng thì database chặn hai việc: trigger `rooms_check_in_use` (phòng đang có khách hoặc
   * đã xếp cho lượt chưa kết thúc) và CHECK `room_availability_capacity` khi trigger
   * `rooms_refresh_totals` giảm tổng phòng từ block đang chạy trở đi. Phần database không
   * thấy (khách quá giờ) do `assertRoomSpare` kiểm. Code không tự ghi tồn phòng.
   *
   * Đổi hạng chỉ được khi phòng chưa từng có lượt ở nào và không đang khoá bán app (trigger
   * `rooms_check_type_change` chặn lại lần nữa, xem migration `doi-hang-phong`). Khi đó phòng
   * không có dòng nào trong room_block_usage, nên `rooms_refresh_totals` tính đúng tổng phòng
   * của cả hai hạng từ block đang chạy; block đã qua giữ nguyên. Hạng cũ mất một phòng đang
   * bán thì kiểm như ngừng phòng.
   *
   * Thứ tự khoá: room_types (theo id) -> rooms -> room_availability, như giữ chỗ và xếp phòng.
   * Sửa mã hoặc đổi hạng thì khoá dòng phòng FOR UPDATE, để xếp hàng với lệnh gán phòng (khoá
   * FOR KEY SHARE qua khoá ngoại của booking_rooms): lượt vừa gán xong thì thấy được.
   */
  async updateRoom(
    actor: StaffUser,
    roomId: string,
    input: UpdateRoom,
  ): Promise<RoomCreated> {
    // Chỗ giữ đã hết 10 phút không được chặn việc ngừng hay đổi hạng phòng. Transaction riêng
    // vì nó khoá bookings trước room_types.
    if (input.isActive === false || input.roomTypeId !== undefined) {
      await this.bookings.releaseExpiredHolds(actor.hotelId);
    }
    try {
      return await this.db.transaction(async (tx) => {
        await this.authorize(tx, actor);
        const { rows: types } = await tx.query<{ id: string; code: string }>(
          `SELECT id, code FROM room_types
           WHERE hotel_id = $2 AND (
             id = (SELECT room_type_id FROM rooms WHERE id = $1 AND hotel_id = $2)
             OR id = $3
           )
           ORDER BY id FOR NO KEY UPDATE`,
          [roomId, actor.hotelId, input.roomTypeId ?? null],
        );
        // Đọc sau khi đã có khoá hạng, để hai người bấm cùng lúc chỉ ghi một lần.
        const strong =
          input.code !== undefined || input.roomTypeId !== undefined;
        const { rows } = await tx.query<RoomCreated>(
          `SELECT id, room_type_id AS "roomTypeId", code, is_active AS "isActive"
           FROM rooms WHERE id = $1 AND hotel_id = $2
           FOR ${strong ? 'UPDATE' : 'NO KEY UPDATE'}`,
          [roomId, actor.hotelId],
        );
        const before = rows[0];
        if (!before) throw new NotFoundException('Không tìm thấy phòng');
        const typeCode = (id: string) => types.find((t) => t.id === id)?.code;
        // Người khác vừa đổi hạng của phòng sau lúc mình đọc: chưa khoá đúng hạng.
        if (typeCode(before.roomTypeId) === undefined) {
          throw conflict(
            'Phòng vừa được người khác sửa, hãy thử lại',
            'room_changed',
          );
        }
        if (input.roomTypeId !== undefined && !typeCode(input.roomTypeId)) {
          throw new NotFoundException('Không tìm thấy hạng phòng');
        }
        const after: RoomCreated = {
          id: before.id,
          roomTypeId: input.roomTypeId ?? before.roomTypeId,
          code: input.code ?? before.code,
          isActive: input.isActive ?? before.isActive,
        };
        const codeChanged = after.code !== before.code;
        const typeChanged = after.roomTypeId !== before.roomTypeId;
        const activeChanged = after.isActive !== before.isActive;
        if (!codeChanged && !typeChanged && !activeChanged) return before;

        if (typeChanged) await this.assertTypeChangeable(tx, roomId);
        // Chỉ ghi cột đổi thật: trigger tồn phòng chạy theo cột có trong SET.
        const set: string[] = [];
        const values: unknown[] = [roomId, actor.hotelId];
        const assign = (column: string, value: unknown) => {
          values.push(value);
          set.push(column + ' = $' + String(values.length));
        };
        if (codeChanged) assign('code', after.code);
        if (typeChanged) assign('room_type_id', after.roomTypeId);
        if (activeChanged) assign('is_active', after.isActive);
        await tx.query(
          `UPDATE rooms SET ${set.join(', ')} WHERE id = $1 AND hotel_id = $2`,
          values,
        );
        // Hạng cũ mất một phòng đang bán (ngừng, hoặc chuyển sang hạng khác).
        if (before.isActive && (typeChanged || !after.isActive)) {
          await this.assertRoomSpare(tx, before, actor);
        }

        const record = (
          action: AuditAction,
          details: Record<string, string | boolean | null>,
        ) =>
          this.audit.record(tx, {
            hotelId: actor.hotelId,
            actorId: actor.id,
            action,
            target: { type: 'room', id: roomId },
            details,
          });
        if (codeChanged) {
          await record('room.code_updated', {
            codeFrom: before.code,
            codeTo: after.code,
            roomTypeId: before.roomTypeId,
          });
        }
        if (typeChanged) {
          await record('room.type_changed', {
            code: after.code,
            roomTypeIdFrom: before.roomTypeId,
            roomTypeIdTo: after.roomTypeId,
            roomTypeCodeFrom: typeCode(before.roomTypeId) ?? null,
            roomTypeCodeTo: typeCode(after.roomTypeId) ?? null,
          });
        }
        if (activeChanged) {
          await record(after.isActive ? 'room.activated' : 'room.deactivated', {
            code: after.code,
            roomTypeId: after.roomTypeId,
          });
        }
        return after;
      });
    } catch (error) {
      rethrow(error);
    }
  }

  /**
   * Đổi hạng chỉ khi phòng chưa từng có lượt ở nào (mọi trạng thái, kể cả đã trả, đã huỷ) và
   * không đang khoá bán app. Gọi sau khi đã khoá dòng phòng FOR UPDATE.
   */
  private async assertTypeChangeable(
    tx: pg.ClientBase,
    roomId: string,
  ): Promise<void> {
    const { rows } = await tx.query<{ used: boolean; locked: boolean }>(
      `SELECT EXISTS (SELECT 1 FROM booking_rooms WHERE room_id = $1) AS used,
         EXISTS (SELECT 1 FROM room_locks WHERE room_id = $1) AS locked`,
      [roomId],
    );
    if (rows[0].used) throw roomHasStays();
    if (rows[0].locked) throw roomLocked();
  }

  /**
   * Gọi SAU khi đã ngừng phòng hoặc đổi hạng, cùng transaction, với hạng cũ của phòng: tổng
   * phòng trigger vừa tính phải đủ cho cả
   * khách quá giờ, ở mọi block từ block đang chạy (CHECK không biết khách quá giờ). Block chưa
   * có dòng là chưa có đơn nào; khách quá giờ ở đó luôn nằm trong phòng còn hoạt động.
   */
  private async assertRoomSpare(
    tx: pg.ClientBase,
    room: RoomCreated,
    actor: StaffUser,
  ): Promise<void> {
    const { rowCount } = await tx.query(
      `WITH overstay AS (${overstayBlocksSql('br.hotel_id = $2', '$3')})
       SELECT 1
       FROM room_availability a
       JOIN overstay o
         ON o.room_type_id = a.room_type_id AND o.block_start = a.block_start
       WHERE a.room_type_id = $1
         AND a.block_start >= date_bin('30 minutes', now(), 'epoch'::timestamptz)
         AND a.total_rooms - a.booked - a.held - a.blocked - o.n < 0
       LIMIT 1`,
      [room.roomTypeId, actor.hotelId, this.bookings.overstayMinutes],
    );
    if (rowCount) throw roomNeeded();
  }
}
