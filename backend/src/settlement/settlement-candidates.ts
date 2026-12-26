/**
 * View `booking_settlement` của khách sạn `$1`, chỉ tính cho các đơn trong `candidates` (truy
 * vấn trả cột `booking_id`, không trùng). Lọc view theo khách sạn hay `settle_on` thì PostgreSQL
 * vẫn cộng lượt ở và khoản tiền của **mọi** đơn mọi khách sạn; tra theo từng mã đơn thì không.
 * `OFFSET 0` giữ cách tra từng đơn đó. Nơi gọi vẫn phải lọc `settle_on` chính xác.
 */
export function settlementOf(candidates: string): string {
  return `(${candidates}) picked CROSS JOIN LATERAL (
    SELECT * FROM booking_settlement one
    WHERE one.booking_id = picked.booking_id AND one.hotel_id = $1 OFFSET 0) s`;
}

/**
 * Đơn của khách sạn `$1` có thể có `settle_on` từ `from` đến `to` (biểu thức ngày). `settle_on`
 * là ngày ra muộn nhất nên đơn phải có lượt ra trong khoảng đó; nới mỗi đầu hai ngày để đúng với
 * mọi múi giờ. Biểu thức `COALESCE` khớp chỉ mục `booking_rooms_left_idx`.
 */
export function leftBetween(from: string, to: string): string {
  return `SELECT br.booking_id FROM booking_rooms br WHERE br.hotel_id = $1
    AND COALESCE(br.checked_out_at, br.ends_at) >= (${from})::timestamptz - interval '2 days'
    AND COALESCE(br.checked_out_at, br.ends_at) < (${to})::timestamptz + interval '3 days'`;
}
