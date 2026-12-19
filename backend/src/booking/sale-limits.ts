import pg from 'pg';
import { overstayBlocksSql } from './overstay.js';

/**
 * Khoá tạm phòng và số phòng mở bán (docs/nghiep-vu-khach-san.md mục 8, "Khoá phòng và số
 * phòng mở bán"). Chỉ áp cho đơn MỚI của app Khách: tra phòng của app (`roomsLeft`) và giữ
 * chỗ của app. Quầy, kênh và đơn đã có không đổi.
 *
 * Số app còn bán ở một (hạng, block):
 *   mặc định = tồn của hạng (như trước) - phòng đang khoá còn trống ở block đó
 *   có mốc    = LEAST(mặc định, sale_cap_left(hạng, block))
 * Số mở bán chỉ làm giảm, không bao giờ làm tăng số bán được so với mặc định. Khung giờ
 * nhiều block lấy số nhỏ nhất. Hai hàm SQL nằm ở migration `khoa-phong-so-mo-ban`.
 */
export function guestLeftSql(type: string, block: string, base: string) {
  const fallback = `(${base} - locked_free_rooms(${type}, ${block}, NULL))`;
  return `LEAST(${fallback}, COALESCE(sale_cap_left(${type}, ${block}), ${fallback}))`;
}

/**
 * Khoá các hạng theo thứ tự id. Giữ chỗ của app, khoá/mở khoá phòng và nhập số mở bán đều
 * khoá hạng trước khi ghi, nên xếp hàng với nhau: đơn app "tạo sau lúc nhập" là đơn lấy
 * được khoá sau, và mốc giờ ghi bằng `clock_timestamp()` sau khi đã có khoá.
 */
export async function lockRoomTypesForSale(
  tx: pg.PoolClient,
  roomTypeIds: string[],
): Promise<void> {
  await tx.query(
    `SELECT 1 FROM room_types WHERE id = ANY ($1::uuid[]) ORDER BY id FOR NO KEY UPDATE`,
    [roomTypeIds],
  );
}

/**
 * Gọi SAU khi đã ghi lượt ở mới của app (cùng transaction, đã khoá hạng): mọi block của
 * các lượt này phải còn số app bán được không âm, tính cả chính các lượt vừa ghi. Không
 * thì ném lỗi cùng tên ràng buộc `room_availability_capacity` để báo hết phòng (`sold_out`).
 */
export async function assertGuestSaleable(
  tx: pg.PoolClient,
  hotelId: string,
  stayIds: string[],
  overstayMinutes: number,
): Promise<void> {
  const { rowCount } = await tx.query(
    `WITH stay AS (
       SELECT DISTINCT COALESCE(r.room_type_id, br.room_type_id) AS t, blk AS b
       FROM booking_rooms br
       LEFT JOIN rooms r ON r.id = br.room_id
       CROSS JOIN LATERAL blocks_of(br.occupied) AS blk
       WHERE br.id = ANY ($1::uuid[]) AND br.counted_as IS NOT NULL
     ),
     overstay AS (${overstayBlocksSql('br.hotel_id = $2', '$3')})
     SELECT 1
     FROM stay s
     JOIN room_availability a ON a.room_type_id = s.t AND a.block_start = s.b
     LEFT JOIN overstay o ON o.room_type_id = s.t AND o.block_start = s.b
     WHERE ${guestLeftSql(
       's.t',
       's.b',
       'a.total_rooms - a.booked - a.held - a.blocked - COALESCE(o.n, 0)',
     )} < 0
     LIMIT 1`,
    [stayIds, hotelId, overstayMinutes],
  );
  if (rowCount) {
    const error = new pg.DatabaseError(
      'het phong: tinh ca khoa phong va so mo ban',
      0,
      'error',
    );
    error.code = '23514';
    error.constraint = 'room_availability_capacity';
    throw error;
  }
}
