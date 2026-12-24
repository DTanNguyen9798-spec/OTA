import { z } from 'zod';

/** Báo cáo ngày, chỉ đọc (docs/nghiep-vu-khach-san.md, mục 3 "Báo cáo ngày"). */
const dateMessage = { message: 'Ngày dạng YYYY-MM-DD, năm 2000–2099' };

/** Một ngày lịch 00:00–24:00 theo giờ của khách sạn. */
export const dailyReportQuerySchema = z.strictObject({
  date: z.iso.date(dateMessage).regex(/^20/, dateMessage),
});
export type DailyReportQuery = z.infer<typeof dailyReportQuerySchema>;

/** Tiền ghi trong ngày bằng một hình thức. Hai số tách riêng, không trừ sẵn. */
export interface DailyMoney {
  /** Các khoản thu, chưa trừ phần hoàn/sửa bớt. */
  receivedVnd: number;
  /** Hoàn hoặc sửa bớt ghi trong ngày, số dương. Database không phân biệt hai loại. */
  reducedVnd: number;
}

export interface DailyReport {
  date: string;
  /** Hôm nay theo giờ khách sạn; bằng `date` thì ngày chưa hết. */
  today: string;
  /** Lượt vào, lượt ra: đơn vị là phòng. Chuyển phòng không thêm lượt. */
  stays: { checkedIn: number; checkedOut: number };
  /** Theo lúc ghi khoản thu. Cố ý không có tổng tiền mặt cộng chuyển khoản. */
  money: {
    cash: DailyMoney;
    /**
     * `unconfirmedVnd` là phần của `receivedVnd` (chưa trừ hoàn/sửa bớt), xét theo trạng thái
     * duyệt lúc này.
     */
    banking: DailyMoney & { unconfirmedVnd: number };
  };
  /** Đơn vị là đơn. */
  bookings: { cancelled: number; noShow: number };
  /** Lúc gọi, không theo `date`. */
  now: { pendingReviews: number };
}

/** Một dòng như đọc từ database. */
export interface DailyReportDbRow {
  checkedIn: number;
  checkedOut: number;
  cashReceived: number;
  cashReduced: number;
  bankingReceived: number;
  bankingReduced: number;
  bankingUnconfirmed: number;
  cancelled: number;
  noShow: number;
  pendingReviews: number;
}

export function toDailyReport(
  date: string,
  today: string,
  r: DailyReportDbRow,
): DailyReport {
  return {
    date,
    today,
    stays: { checkedIn: r.checkedIn, checkedOut: r.checkedOut },
    money: {
      cash: { receivedVnd: r.cashReceived, reducedVnd: r.cashReduced },
      banking: {
        receivedVnd: r.bankingReceived,
        reducedVnd: r.bankingReduced,
        unconfirmedVnd: r.bankingUnconfirmed,
      },
    },
    bookings: { cancelled: r.cancelled, noShow: r.noShow },
    now: { pendingReviews: r.pendingReviews },
  };
}
