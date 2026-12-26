import pg from 'pg';

/**
 * Khách ở quá giờ chưa trả phòng (docs/nghiep-vu-khach-san.md mục 8). Quy tắc đã
 * chốt 24/12/2026 (câu 29): phòng còn bận cho tới khi quầy bấm trả phòng, giữ trước từng khối
 * `minutes` phút (mặc định 30) cộng phút dọn của lượt đó, tính từ bây giờ.
 *
 * Không sửa `occupied` hay `room_availability` (không cần migration): phần bận thêm chỉ
 * được trừ lúc tra phòng trống, và được kiểm lại sau khi ghi trong mọi transaction làm
 * tăng số phòng bán của hạng (`assertTypeCapacity`).
 */
export const DEFAULT_OVERSTAY_HOLD_MINUTES = 30;
export const MAX_OVERSTAY_HOLD_MINUTES = 1440;

/** Sai dạng thì báo lỗi lúc khởi động, không lặng lẽ dùng số mặc định. */
export function readOverstayHoldMinutes(env: NodeJS.ProcessEnv): number {
  const name = 'OVERSTAY_HOLD_MINUTES';
  const raw = env[name]?.trim();
  if (!raw) return DEFAULT_OVERSTAY_HOLD_MINUTES;
  const value = Number(raw);
  if (!/^\d+$/.test(raw) || value > MAX_OVERSTAY_HOLD_MINUTES) {
    throw new Error(
      `${name} phải là số nguyên từ 0 đến ${MAX_OVERSTAY_HOLD_MINUTES}`,
    );
  }
  return value;
}

/**
 * Các block bận thêm do khách quá giờ: `(hotel_id, room_type_id, block_start, n)`.
 *
 * Lượt `checked_in` có giờ ra đã qua thì phòng coi như bận từ hết khoảng chiếm cũ (không
 * lùi về block đã qua) tới `now() + minutes + phút dọn`, làm tròn lên trọn block như
 * `blocks_of`. Block còn chạm khoảng chiếm cũ thì bỏ (đã đếm rồi). Lượt sau đã xếp vào
 * chính phòng này vẫn bị đếm riêng: khách đó không vào được phòng, phải có phòng khác
 * cùng hạng, nên đếm hai là đúng nhu cầu thật (thận trọng, có thể báo hết sớm hơn).
 * Hạng lấy theo phòng thật (phòng đang có khách thì không đổi hạng được).
 *
 * `hotelFilter` là điều kiện trên `br.hotel_id`, `minutes` là tham số số phút.
 * Dùng `now()` (giờ mở transaction), cùng gốc giờ cho mọi dòng trong một câu lệnh.
 */
export function overstayBlocksSql(
  hotelFilter: string,
  minutes: string,
): string {
  return `
    SELECT br.hotel_id, r.room_type_id, blk AS block_start, count(*)::int AS n
    FROM booking_rooms br
    JOIN rooms r ON r.id = br.room_id
    CROSS JOIN LATERAL blocks_of(tstzrange(
      GREATEST(upper(br.occupied), now()),
      now() + make_interval(mins => (${minutes})::int + br.cleaning_minutes)
    )) AS blk
    WHERE ${hotelFilter}
      AND br.status = 'checked_in' AND br.ends_at <= now()
      AND NOT (tstzrange(blk, blk + interval '30 minutes') && br.occupied)
    GROUP BY br.hotel_id, r.room_type_id, blk`;
}

/** Các block mà một lượt ở đang làm tăng số phòng bận, theo hạng thật. */
export interface TypeBlocks {
  types: string[];
  blocks: Date[];
}

const TYPE_BLOCKS = `
  SELECT COALESCE(r.room_type_id, br.room_type_id) AS t, blk AS b
  FROM booking_rooms br
  LEFT JOIN rooms r ON r.id = br.room_id
  CROSS JOIN LATERAL blocks_of(br.occupied) AS blk
  WHERE br.id = ANY ($1::uuid[]) AND br.counted_as IS NOT NULL
    -- Tồn đếm theo phòng: block mà lượt khác trong cùng phòng đã chiếm thì không tính,
    -- để không báo hết oan (và không bỏ sót khi chuyển ra khỏi phòng dùng chung block).
    AND NOT EXISTS (
      SELECT 1 FROM booking_rooms o
      WHERE o.room_id = br.room_id AND o.id <> ALL ($1::uuid[])
        -- Đã gán phòng thì ba trạng thái này đúng bằng counted_as IS NOT NULL; viết như
        -- booking_rooms_no_overlap để dùng chỉ mục của ràng buộc đó.
        AND o.status IN ('reserved', 'checked_in', 'checked_out')
        AND o.occupied && tstzrange(blk, blk + interval '30 minutes'))`;

/** Chụp lại trước khi sửa các lượt ở đã có (đã khoá dòng). Lượt mới thì bỏ qua bước này. */
export async function snapshotTypeBlocks(
  tx: pg.PoolClient,
  bookingRoomIds: string[],
): Promise<TypeBlocks> {
  const { rows } = await tx.query<{ t: string; b: Date }>(TYPE_BLOCKS, [
    bookingRoomIds,
  ]);
  return { types: rows.map((row) => row.t), blocks: rows.map((row) => row.b) };
}

export const EMPTY_TYPE_BLOCKS: TypeBlocks = { types: [], blocks: [] };

/**
 * Gọi SAU khi đã ghi `booking_rooms`, trong cùng transaction. Ở mỗi (hạng, block) mà các
 * lượt `after` chiếm nhiều hơn `before` (bán thêm), số phòng còn lại trừ cả phòng khách
 * quá giờ phải không âm; không thì ném lỗi cùng tên ràng buộc `room_availability_capacity`
 * để báo "hết phòng" như database. Chỗ chỉ giảm hoặc giữ nguyên (trả phòng, huỷ, không
 * đến) thì không kiểm, để không chặn việc nhả phòng khi đang thiếu. Chuyển phòng cùng hạng
 * VẪN có thể bị chặn: phòng cũ còn tính bận tới hết phút dọn (block đang chạy), phòng mới
 * bận từ bây giờ, nên block đó tăng một phòng, giống ràng buộc của database.
 *
 * Đồng thời: trigger đã khoá `FOR UPDATE` đúng các dòng `room_availability` vừa tăng,
 * nên hai transaction bán cùng block xếp hàng; câu này chạy sau, ở READ COMMITTED thấy
 * số đã commit của bên trước.
 */
export async function assertTypeCapacity(
  tx: pg.PoolClient,
  hotelId: string,
  before: TypeBlocks,
  afterIds: string[],
  minutes: number,
): Promise<void> {
  const { rowCount } = await tx.query(
    `WITH grown AS (
       SELECT t, b FROM (
         SELECT t, b, 1 AS n FROM (${TYPE_BLOCKS}) x
         UNION ALL
         SELECT t, b, -1 FROM unnest($3::uuid[], $4::timestamptz[]) AS y (t, b)
       ) d
       GROUP BY t, b HAVING sum(n) > 0
     ),
     overstay AS (${overstayBlocksSql('br.hotel_id = $2', '$5')})
     SELECT 1
     FROM grown g
     JOIN room_availability a ON a.room_type_id = g.t AND a.block_start = g.b
     LEFT JOIN overstay o ON o.room_type_id = g.t AND o.block_start = g.b
     WHERE a.total_rooms - a.booked - a.held - a.blocked - COALESCE(o.n, 0) < 0
     LIMIT 1`,
    [afterIds, hotelId, before.types, before.blocks, minutes],
  );
  if (rowCount) {
    const error = new pg.DatabaseError(
      'het phong: tinh ca phong khach o qua gio',
      0,
      'error',
    );
    error.code = '23514';
    error.constraint = 'room_availability_capacity';
    throw error;
  }
}
