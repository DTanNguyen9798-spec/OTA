import { z } from 'zod';

/**
 * Báo cáo tổng theo kênh, chỉ đọc (docs/nghiep-vu-khach-san.md, mục 3). Số từng đơn lấy
 * nguyên từ view `booking_settlement`; ở đây chỉ gom và cộng.
 */
const MAX_DAYS = 366;
const dateMessage = { message: 'Ngày dạng YYYY-MM-DD, năm 2000–2099' };
const date = z.iso.date(dateMessage).regex(/^20/, dateMessage);

/** Khoảng ngày theo giờ của khách sạn, gồm cả hai đầu. */
export const channelReportQuerySchema = z
  .strictObject({ from: date, to: date })
  .refine((v) => v.from <= v.to, {
    message: 'Ngày bắt đầu phải trước hoặc bằng ngày kết thúc',
  })
  .refine(
    (v) => (Date.parse(v.to) - Date.parse(v.from)) / 86_400_000 < MAX_DAYS,
    { message: `Khoảng ngày tối đa ${MAX_DAYS} ngày` },
  );
export type ChannelReportQuery = z.infer<typeof channelReportQuerySchema>;

/**
 * Kênh khách trả thẳng cho khách sạn: bình thường không có điều khoản, không có công nợ.
 * Ngoài hai kênh hệ thống còn có kênh nhắn tin (cột `channels.is_messaging`).
 */
const OWN_SYSTEM_CHANNELS = ['walk_in', 'direct'];

/** Đơn theo ngày ghi nhận (`confirmed_at`). Tiền chỉ cộng đơn `counted`. */
export interface ChannelRecorded {
  /** Đơn tính doanh thu. */
  bookings: number;
  /** Giá trị đơn = giá thật − khách sạn tự giảm. */
  valueVnd: number;
  /** Tiền đơn khách sạn thu, gồm cả chuyển khoản chưa duyệt. */
  hotelCollectedVnd: number;
  /** Thu thêm tại quầy, không nằm trong giá trị đơn. */
  extraCollectedVnd: number;
  /** Đơn vào tổng còn chuyển khoản chưa duyệt hoặc lệch: tiền đã thu có thể đổi. */
  bookingsWithUnconfirmedBanking: number;
  /** Ba số dưới là đơn không vào tổng. */
  open: number;
  notCounted: number;
  needsReview: number;
}

/** Công nợ theo ngày check-out, cùng cách tính với đối soát G2J. */
export interface ChannelSettled {
  /** Đơn đã tính đủ công nợ. */
  bookings: number;
  commissionVnd: number;
  serviceFeeVnd: number;
  /**
   * Kênh còn phải trả khách sạn, âm = khách sạn nợ kênh. `null` = mọi đơn đều thiếu điều
   * khoản: không điền số 0 thay cho "chưa biết".
   */
  channelNetVnd: number | null;
  /** Đơn tính doanh thu nhưng kênh thiếu hoa hồng hoặc phí: chưa nằm trong công nợ. */
  missingTerms: number;
  open: number;
  needsReview: number;
  /** Đơn đã vào công nợ nhưng còn chuyển khoản chưa duyệt hoặc lệch: số có thể đổi. */
  bookingsWithUnconfirmedBanking: number;
}

export interface ChannelReportRow {
  channelCode: string;
  channelName: string;
  recorded: ChannelRecorded;
  /** `null` = kênh khách trả thẳng, không có công nợ. */
  settled: ChannelSettled | null;
}

export interface ChannelReport {
  from: string;
  to: string;
  /** Tổng mọi kênh, theo ngày ghi nhận. */
  totals: ChannelRecorded;
  channels: ChannelReportRow[];
}

/** Một dòng như đọc từ database, mỗi kênh một dòng. */
export interface ChannelReportDbRow {
  channelCode: string;
  channelName: string;
  recBookings: number;
  recValue: number;
  recCollected: number;
  recExtra: number;
  recBanking: number;
  recOpen: number;
  recNotCounted: number;
  recReview: number;
  setBookings: number;
  setCommission: number;
  setFee: number;
  setNet: number;
  setMissing: number;
  setOpen: number;
  setReview: number;
  setBanking: number;
  /** Khách sạn có điều khoản kênh này áp dụng trong kỳ, kể cả dòng còn thiếu số. */
  hasTerms: boolean;
  /** Kênh nhắn tin (Zalo, Facebook...): khách trả thẳng khách sạn. */
  isMessaging: boolean;
}

function toRow(r: ChannelReportDbRow): ChannelReportRow {
  // Kênh trực tiếp mà đã khai điều khoản thì vẫn hiện, kể cả khi thiếu số để tính.
  const noDebt =
    (OWN_SYSTEM_CHANNELS.includes(r.channelCode) || r.isMessaging) &&
    !r.hasTerms;
  return {
    channelCode: r.channelCode,
    channelName: r.channelName,
    recorded: {
      bookings: r.recBookings,
      valueVnd: r.recValue,
      hotelCollectedVnd: r.recCollected,
      extraCollectedVnd: r.recExtra,
      bookingsWithUnconfirmedBanking: r.recBanking,
      open: r.recOpen,
      notCounted: r.recNotCounted,
      needsReview: r.recReview,
    },
    settled: noDebt
      ? null
      : {
          bookings: r.setBookings,
          commissionVnd: r.setCommission,
          serviceFeeVnd: r.setFee,
          channelNetVnd:
            r.setBookings === 0 && r.setMissing > 0 ? null : r.setNet,
          missingTerms: r.setMissing,
          open: r.setOpen,
          needsReview: r.setReview,
          bookingsWithUnconfirmedBanking: r.setBanking,
        },
  };
}

export function toChannelReport(
  query: ChannelReportQuery,
  rows: ChannelReportDbRow[],
): ChannelReport {
  const totals: ChannelRecorded = {
    bookings: 0,
    valueVnd: 0,
    hotelCollectedVnd: 0,
    extraCollectedVnd: 0,
    bookingsWithUnconfirmedBanking: 0,
    open: 0,
    notCounted: 0,
    needsReview: 0,
  };
  const channels = rows.map(toRow);
  for (const { recorded } of channels) {
    for (const key of Object.keys(totals) as (keyof ChannelRecorded)[]) {
      totals[key] += recorded[key];
    }
  }
  return { from: query.from, to: query.to, totals, channels };
}
