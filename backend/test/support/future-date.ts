const DAY = 24 * 60 * 60_000;
const VN_OFFSET = 7 * 60 * 60_000;

/**
 * Chủ nhật đầu tiên (giờ Việt Nam) cách hôm nay ít nhất 14 ngày, cộng thêm `plusDays`, dạng
 * `YYYY-MM-DD`. Dùng thay ngày cứng cho booking phải nằm ở tương lai; cùng `plusDays` thì cùng thứ
 * trong tuần, để giá không đổi theo ngày chạy test.
 */
export function futureDate(plusDays = 0): string {
  const earliest = new Date(Date.now() + VN_OFFSET + 14 * DAY);
  const toSunday = (7 - earliest.getUTCDay()) % 7;
  return new Date(earliest.getTime() + (toSunday + plusDays) * DAY)
    .toISOString()
    .slice(0, 10);
}
