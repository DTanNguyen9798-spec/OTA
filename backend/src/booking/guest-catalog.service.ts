import { Injectable } from '@nestjs/common';
import { DatabaseService } from '../database/database.service.js';
import {
  BOOKING_RULES_SELECT,
  type BookingRules,
} from '../hotel/booking-rules.js';
import { invalidWindow } from './booking.errors.js';
import { STAY_TYPES, type StayType } from './booking.service.js';
import type { HotelSearch, OffersQuery } from './guest.schemas.js';
import { distanceKm } from './geo-distance.js';
import { ELIGIBLE_HOTEL, hotelNotFound } from './guest-hotel.js';
import { isGuestWindow } from './guest-window.js';
import { overstayBlocksSql, readOverstayHoldMinutes } from './overstay.js';
import { effectiveRate, RATE_RULES_JSON, type RateRule } from './rate-rule.js';
import { quoteVnd, ROOM_RATE_JSON, type RoomRate } from './room-rate.js';
import { guestLeftSql } from './sale-limits.js';

const HOTEL_SELECT = `
  SELECT h.id, h.name, h.timezone, a.id AS "areaId", a.name AS "areaName", now() AS now,
    a.center_lat AS "areaLat", a.center_lng AS "areaLng", h.lat AS "hotelLat", h.lng AS "hotelLng",
    h.address, h.phone,
    ${BOOKING_RULES_SELECT} AS rules
  FROM hotels h JOIN areas a ON a.id = h.area_id`;

export interface AreaView {
  id: string;
  name: string;
}

export interface HotelListingView {
  id: string;
  name: string;
  areaId: string;
  areaName: string;
  /**
   * Từ tâm khu vực tới khách sạn (1 chữ số thập phân), không phải từ khách: app không gửi
   * vị trí khách. null: khu vực hoặc khách sạn chưa có toạ độ.
   */
  distanceKm: number | null;
  /** Của khách sạn, để khách tìm đường. null: chưa nhập. */
  address: string | null;
  lat: number | null;
  lng: number | null;
  /** Số công khai của khách sạn, chỉ gồm chữ số. null: chưa nhập. */
  phone: string | null;
  stayTypes: StayType[];
  /** Quy tắc nhận khách của khách sạn này. */
  rules: BookingRules;
  /**
   * Giá thấp nhất trong các hạng còn phòng; hết phòng thì trong mọi hạng. null: chưa hạng
   * nào có giá.
   */
  fromPriceVnd: number | null;
  roomsLeft: number;
}

export interface RoomOfferView {
  roomTypeId: string;
  name: string;
  /** Khách sạn nhập ở màn hạng phòng; rỗng: chưa nhập. */
  description: string;
  amenities: string[];
  roomsLeft: number;
  /** Giá tham khảo cho khung giờ đã chọn (room-rate.ts). null: hạng chưa có giá. */
  priceVnd: number | null;
}

interface HotelRow {
  id: string;
  name: string;
  timezone: string;
  areaId: string;
  areaName: string;
  areaLat: number | null;
  areaLng: number | null;
  hotelLat: number | null;
  hotelLng: number | null;
  address: string | null;
  phone: string | null;
  now: Date;
  rules: BookingRules;
}

interface TypeRow {
  hotelId: string;
  roomTypeId: string;
  name: string;
  description: string;
  amenities: string[];
  roomsLeft: number;
  /** Giá thường; giá thật cho khung giờ đã chọn còn phải qua `rules`. */
  rate: RoomRate | null;
  rules: RateRule[];
}

/**
 * Danh mục cho app Khách: chỉ đọc, không ghi gì vào database. Chỉ trả những gì app cần
 * hiện, không trả mã khách sạn, phút dọn phòng hay số phòng của hạng.
 */
@Injectable()
export class GuestCatalogService {
  private readonly overstayMinutes = readOverstayHoldMinutes(process.env);

  constructor(private readonly db: DatabaseService) {}

  /** Khu vực đang có ít nhất một khách sạn nhận đặt. */
  areas(): Promise<AreaView[]> {
    return this.db.query<AreaView>(
      `SELECT a.id, a.name FROM areas a
       WHERE EXISTS (SELECT 1 FROM hotels h WHERE h.area_id = a.id AND ${ELIGIBLE_HOTEL})
       ORDER BY a.sort_order, a.name`,
    );
  }

  /**
   * Khách sạn trong khu vực, còn phòng trước, rồi theo tên. Khung giờ sai với mọi khách sạn
   * trong khu vực thì báo `invalid_window` thay vì trả danh sách rỗng.
   */
  async hotels(
    search: HotelSearch,
    device: Buffer | null,
  ): Promise<HotelListingView[]> {
    const candidates = await this.db.query<HotelRow>(
      `${HOTEL_SELECT} WHERE h.area_id = $1 AND ${ELIGIBLE_HOTEL}
       ORDER BY h.name, h.id`,
      [search.areaId],
    );
    const hotels = candidates.filter((hotel) => this.fits(hotel, search));
    if (candidates.length > 0 && hotels.length === 0) throw invalidWindow();

    const types = await this.roomTypes(
      hotels.map((hotel) => hotel.id),
      search,
      device,
    );
    const left = new Map<string, number>();
    const byHotel = new Map<string, TypeRow[]>();
    for (const type of types) {
      left.set(type.hotelId, (left.get(type.hotelId) ?? 0) + type.roomsLeft);
      byHotel.set(type.hotelId, [...(byHotel.get(type.hotelId) ?? []), type]);
    }
    return hotels
      .map((hotel) => ({
        id: hotel.id,
        name: hotel.name,
        areaId: hotel.areaId,
        areaName: hotel.areaName,
        distanceKm: distanceKm(
          { lat: hotel.areaLat, lng: hotel.areaLng },
          { lat: hotel.hotelLat, lng: hotel.hotelLng },
        ),
        address: hotel.address,
        lat: hotel.hotelLat,
        lng: hotel.hotelLng,
        phone: hotel.phone,
        stayTypes: [...STAY_TYPES],
        rules: hotel.rules,
        fromPriceVnd: this.fromPrice(
          byHotel.get(hotel.id) ?? [],
          search,
          hotel.timezone,
        ),
        roomsLeft: left.get(hotel.id) ?? 0,
      }))
      .sort((a, b) => Number(b.roomsLeft > 0) - Number(a.roomsLeft > 0));
  }

  /** Các hạng phòng của một khách sạn nhận đặt, kể cả hạng đã hết phòng. */
  async offers(
    hotelId: string,
    query: OffersQuery,
    device: Buffer | null,
  ): Promise<RoomOfferView[]> {
    const [hotel] = await this.db.query<HotelRow>(
      `${HOTEL_SELECT} WHERE h.id = $1 AND ${ELIGIBLE_HOTEL}`,
      [hotelId],
    );
    if (!hotel) throw hotelNotFound();
    if (!this.fits(hotel, query)) throw invalidWindow();
    const types = await this.roomTypes([hotel.id], query, device);
    return types.map((type) => ({
      roomTypeId: type.roomTypeId,
      name: type.name,
      description: type.description,
      amenities: type.amenities,
      roomsLeft: type.roomsLeft,
      priceVnd: this.price(type, query, hotel.timezone),
    }));
  }

  private price(
    type: TypeRow,
    query: OffersQuery,
    timeZone: string,
  ): number | null {
    const rate = effectiveRate(type.rate, type.rules, query.startsAt, timeZone);
    return rate && quoteVnd(rate, query.stayType, query.startsAt, query.endsAt);
  }

  private fromPrice(
    types: TypeRow[],
    query: OffersQuery,
    timeZone: string,
  ): number | null {
    const open = types.filter((type) => type.roomsLeft > 0);
    const prices = (open.length > 0 ? open : types)
      .map((type) => this.price(type, query, timeZone))
      .filter((price) => price !== null);
    return prices.length > 0 ? Math.min(...prices) : null;
  }

  private fits(hotel: HotelRow, query: OffersQuery): boolean {
    return isGuestWindow(
      query.stayType,
      query.startsAt,
      query.endsAt,
      hotel.now,
      hotel.timezone,
      hotel.rules,
    );
  }

  /**
   * Số phòng còn giữ được của từng hạng trong SUỐT khung giờ, cùng cách tính với
   * BookingService.findAvailability, cộng thêm khoá phòng và số phòng mở bán (chỉ áp cho
   * app, cùng công thức với lúc giữ chỗ, sale-limits.ts), và không ghi gì: chỗ giữ đã quá hạn mà chưa được
   * nhả vẫn nằm trong `held`, nên cộng trả lại ở đây thay vì gọi releaseExpiredHolds.
   *
   * `device`: máy đang giữ đúng hạng, loại ở và khung giờ này thì cộng lại chỗ đó và luôn
   * còn ít nhất 1, vì GuestBookingService.hold trả lại chỗ cũ mà không kiểm tồn phòng. Điều
   * kiện (CTE `own`) phải khớp điều kiện `same` ở đó; chỗ giữ khác khung giờ thì không cộng.
   */
  private roomTypes(
    hotelIds: string[],
    query: OffersQuery,
    device: Buffer | null,
  ): Promise<TypeRow[]> {
    if (hotelIds.length === 0) return Promise.resolve([]);
    return this.db.query<TypeRow>(
      // span: các block trọn 30 phút mà khung giờ (cộng phút dọn phòng) chạm tới, giống
      // blocks_of(tstzrange(startsAt, endsAt + phút dọn)) lúc giữ chỗ.
      `WITH span AS MATERIALIZED (
         SELECT h.id AS hotel_id, tstzrange(
           date_bin('30 minutes', $2::timestamptz, 'epoch'::timestamptz),
           date_bin('30 minutes',
             $3::timestamptz + make_interval(mins => h.cleaning_minutes)
               - interval '1 microsecond',
             'epoch'::timestamptz) + interval '30 minutes'
         ) AS blocks
         FROM hotels h WHERE h.id = ANY ($1::uuid[])
       ),
       -- Chỗ giữ quá hạn chưa nhả, chỉ ở các block trong khung giờ.
       overdue AS MATERIALIZED (
         SELECT br.room_type_id, blk AS block_start, count(*) AS n
         FROM span
         JOIN bookings b ON b.hotel_id = span.hotel_id
         JOIN booking_rooms br ON br.booking_id = b.id
         CROSS JOIN LATERAL blocks_of(br.occupied * span.blocks) AS blk
         WHERE b.status = 'held' AND b.hold_expires_at <= now()
           AND br.counted_as = 'held' AND br.occupied && span.blocks
         GROUP BY br.room_type_id, blk
       ),
       -- Chỗ máy này đang giữ mà bấm giữ lại thì nhận lại đúng chỗ đó.
       own AS MATERIALIZED (
         SELECT br.room_type_id, count(*) AS n
         FROM bookings b JOIN booking_rooms br ON br.booking_id = b.id
         WHERE b.device_hash = $5::bytea AND b.status = 'held' AND b.hold_expires_at > now()
           AND br.stay_type = $6 AND br.starts_at = $2 AND br.ends_at = $3
         GROUP BY br.room_type_id
       ),
       -- Phòng khách quá giờ chưa trả: coi như còn bận (overstay.ts).
       overstay AS MATERIALIZED (${overstayBlocksSql('br.hotel_id = ANY ($1::uuid[])', '$4')})
       SELECT rt.hotel_id AS "hotelId", rt.id AS "roomTypeId", rt.name,
         rt.description, rt.amenities,
         GREATEST(LEAST(COALESCE(own.n, 0), 1), LEAST(n.active, (
           -- Mọi block trong khung: block chưa có dòng tồn phòng vẫn có thể bận vì quá giờ.
           -- Trừ thêm phòng khoá và áp số phòng mở bán như lúc giữ chỗ (sale-limits.ts).
           SELECT min(${guestLeftSql(
             'rt.id',
             's.blk',
             `COALESCE(a.total_rooms, n.active)
               - COALESCE(a.booked + a.held + a.blocked, 0)
               + COALESCE(o.n, 0) + COALESCE(own.n, 0) - COALESCE(ov.n, 0)`,
           )})
             FROM blocks_of(span.blocks) AS s (blk)
             LEFT JOIN room_availability a
               ON a.room_type_id = rt.id AND a.block_start = s.blk
             LEFT JOIN overdue o ON o.room_type_id = rt.id AND o.block_start = s.blk
             LEFT JOIN overstay ov ON ov.room_type_id = rt.id AND ov.block_start = s.blk
         )))::int AS "roomsLeft",
         ${ROOM_RATE_JSON} AS rate,
         ${RATE_RULES_JSON} AS rules
       FROM room_types rt JOIN span ON span.hotel_id = rt.hotel_id
       LEFT JOIN own ON own.room_type_id = rt.id
       CROSS JOIN LATERAL (
         SELECT count(*) AS active FROM rooms r WHERE r.room_type_id = rt.id AND r.is_active
       ) n
       WHERE rt.hotel_id = ANY ($1::uuid[])
         AND EXISTS (SELECT 1 FROM rooms r WHERE r.room_type_id = rt.id AND r.is_active)
       ORDER BY rt.hotel_id, rt.sort_order, rt.code`,
      [
        hotelIds,
        query.startsAt,
        query.endsAt,
        this.overstayMinutes,
        device,
        query.stayType,
      ],
    );
  }
}
