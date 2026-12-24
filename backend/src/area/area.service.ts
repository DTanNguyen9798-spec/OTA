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
import { lockActor } from '../staff/lock-actor.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type { StaffUser } from '../staff/staff.types.js';
import type { CreateArea, UpdateArea } from './area.schemas.js';

export interface AreaAdminView {
  id: string;
  name: string;
  sortOrder: number;
  centerLat: number | null;
  centerLng: number | null;
}

export interface HotelAreaView {
  areaId: string | null;
  areaName: string | null;
}

const VIEW = `id, name, sort_order AS "sortOrder",
  center_lat AS "centerLat", center_lng AS "centerLng"`;

const areaMissing = () => new NotFoundException('Không tìm thấy khu vực');
const areaInUse = (hotels: number | null, cause?: unknown) =>
  new ConflictException(
    {
      statusCode: 409,
      message:
        hotels === null
          ? 'Khu vực đang có khách sạn gắn, hãy gỡ khu vực khỏi các khách sạn đó trước khi xoá'
          : `Khu vực đang có ${hotels} khách sạn gắn, hãy gỡ khu vực khỏi các khách sạn đó trước khi xoá`,
      errorCode: 'area_in_use',
    },
    cause === undefined ? undefined : { cause },
  );
const hotelMissing = () => new NotFoundException('Không tìm thấy khách sạn');

/** `areas.name` UNIQUE toàn hệ thống (migration khu-vuc). */
async function nameTaken<T>(work: () => Promise<T>): Promise<T> {
  try {
    return await work();
  } catch (error) {
    if (
      error instanceof pg.DatabaseError &&
      error.constraint === 'areas_name_key'
    ) {
      throw new ConflictException(
        {
          statusCode: 409,
          message: 'Tên khu vực đã có, hãy chọn tên khác',
          errorCode: 'area_name_taken',
        },
        { cause: error },
      );
    }
    throw error;
  }
}

/**
 * Khu vực là dữ liệu chung của cả hệ thống: tạo, sửa do quản trị hệ thống làm và ghi vào
 * nhật ký hệ thống (`platform_audit_log`). Gán, gỡ khu vực cho một khách sạn do chủ làm và
 * ghi vào nhật ký của khách sạn đó (`audit_log`).
 */
@Injectable()
export class AreaService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
    private readonly platformAudit: PlatformAuditService,
  ) {}

  private readonly policy = new StaffPolicy();

  list(): Promise<AreaAdminView[]> {
    return this.db.query<AreaAdminView>(
      `SELECT ${VIEW} FROM areas ORDER BY sort_order, name`,
    );
  }

  create(actor: PlatformAdmin, input: CreateArea): Promise<AreaAdminView> {
    return nameTaken(() =>
      this.db.transaction(async (tx) => {
        await lockPlatformActor(tx, actor);
        const { rows } = await tx.query<AreaAdminView>(
          `INSERT INTO areas (name, sort_order, center_lat, center_lng)
           VALUES ($1, $2, $3, $4) RETURNING ${VIEW}`,
          [
            input.name,
            input.sortOrder,
            input.centerLat ?? null,
            input.centerLng ?? null,
          ],
        );
        const area = rows[0];
        await this.platformAudit.record(tx, {
          actorId: actor.id,
          action: 'area.created',
          target: { type: 'area', id: area.id },
          details: {
            name: area.name,
            sortOrder: area.sortOrder,
            centerLat: area.centerLat,
            centerLng: area.centerLng,
          },
        });
        return area;
      }),
    );
  }

  /** Chỉ ghi nhật ký khi có giá trị đổi thật, kèm giá trị cũ và mới. */
  update(
    actor: PlatformAdmin,
    id: string,
    input: UpdateArea,
  ): Promise<AreaAdminView> {
    return nameTaken(() =>
      this.db.transaction(async (tx) => {
        await lockPlatformActor(tx, actor);
        const { rows: before } = await tx.query<AreaAdminView>(
          `SELECT ${VIEW} FROM areas WHERE id = $1 FOR UPDATE`,
          [id],
        );
        if (before.length === 0) throw areaMissing();
        const { rows } = await tx.query<AreaAdminView>(
          `UPDATE areas SET name = COALESCE($2, name),
             sort_order = COALESCE($3, sort_order),
             center_lat = CASE WHEN $4::boolean THEN $5::double precision ELSE center_lat END,
             center_lng = CASE WHEN $4::boolean THEN $6::double precision ELSE center_lng END
           WHERE id = $1 RETURNING ${VIEW}`,
          [
            id,
            input.name ?? null,
            input.sortOrder ?? null,
            // null là xoá toạ độ nên không dùng COALESCE được.
            input.centerLat !== undefined,
            input.centerLat ?? null,
            input.centerLng ?? null,
          ],
        );
        const old = before[0];
        const updated = rows[0];
        const details: Record<string, string | number | null> = {};
        for (const key of [
          'name',
          'sortOrder',
          'centerLat',
          'centerLng',
        ] as const) {
          if (old[key] !== updated[key]) {
            details[`${key}From`] = old[key];
            details[`${key}To`] = updated[key];
          }
        }
        if (Object.keys(details).length > 0) {
          await this.platformAudit.record(tx, {
            actorId: actor.id,
            action: 'area.updated',
            target: { type: 'area', id },
            details,
          });
        }
        return updated;
      }),
    );
  }

  /**
   * Xoá khu vực chưa gắn khách sạn nào. `FOR UPDATE` chặn việc gán khu vực đang chạy song
   * song (bên gán giữ `FOR KEY SHARE`); khoá ngoại `hotels.area_id` là chốt cuối.
   */
  remove(actor: PlatformAdmin, id: string): Promise<AreaAdminView> {
    return this.db.transaction(async (tx) => {
      await lockPlatformActor(tx, actor);
      const { rows: found } = await tx.query<AreaAdminView>(
        `SELECT ${VIEW} FROM areas WHERE id = $1 FOR UPDATE`,
        [id],
      );
      if (found.length === 0) throw areaMissing();
      const { rows: used } = await tx.query<{ count: number }>(
        'SELECT count(*)::int AS count FROM hotels WHERE area_id = $1',
        [id],
      );
      if (used[0].count > 0) throw areaInUse(used[0].count);
      try {
        await tx.query('DELETE FROM areas WHERE id = $1', [id]);
      } catch (error) {
        if (error instanceof pg.DatabaseError && error.code === '23503') {
          throw areaInUse(null, error);
        }
        throw error;
      }
      const area = found[0];
      await this.platformAudit.record(tx, {
        actorId: actor.id,
        action: 'area.deleted',
        target: { type: 'area', id },
        details: {
          name: area.name,
          sortOrder: area.sortOrder,
          centerLat: area.centerLat,
          centerLng: area.centerLng,
        },
      });
      return area;
    });
  }

  async hotelArea(actor: StaffUser): Promise<HotelAreaView> {
    const [row] = await this.db.query<HotelAreaView>(
      `SELECT h.area_id AS "areaId", a.name AS "areaName"
       FROM hotels h LEFT JOIN areas a ON a.id = h.area_id WHERE h.id = $1`,
      [actor.hotelId],
    );
    if (!row) throw hotelMissing();
    return row;
  }

  /**
   * Gán (`areaId`) hoặc gỡ (`null`) khu vực cho khách sạn của người đăng nhập. Không nhận
   * mã khách sạn từ client. Gỡ thì khách sạn không còn hiện trên app Khách.
   */
  setHotelArea(
    actor: StaffUser,
    areaId: string | null,
  ): Promise<HotelAreaView> {
    return this.db.transaction(async (tx) => {
      // Khoá nhân viên trước mọi khoá khác, xem `lockActor`.
      if (!this.policy.assignHotelArea(await lockActor(tx, actor))) {
        throw new ForbiddenException('Không có quyền đổi khu vực khách sạn');
      }
      const { rows: before } = await tx.query<{ areaId: string | null }>(
        `SELECT area_id AS "areaId" FROM hotels WHERE id = $1 FOR NO KEY UPDATE`,
        [actor.hotelId],
      );
      if (before.length === 0) throw hotelMissing();
      let areaName: string | null = null;
      if (areaId !== null) {
        // KEY SHARE: khu vực không bị xoá giữa chừng, nhưng vẫn đổi tên được.
        const { rows } = await tx.query<{ name: string }>(
          'SELECT name FROM areas WHERE id = $1 FOR KEY SHARE',
          [areaId],
        );
        if (rows.length === 0) throw areaMissing();
        areaName = rows[0].name;
      }
      const from = before[0].areaId;
      if (from !== areaId) {
        await tx.query('UPDATE hotels SET area_id = $2 WHERE id = $1', [
          actor.hotelId,
          areaId,
        ]);
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action:
            areaId === null ? 'hotel.area_unassigned' : 'hotel.area_assigned',
          target: { type: 'hotel', id: actor.hotelId },
          details: { areaIdFrom: from, areaIdTo: areaId },
        });
      }
      return { areaId, areaName };
    });
  }
}
