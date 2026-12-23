import { z } from 'zod';

/**
 * Báo cáo đối soát G2J, chỉ đọc (docs/nghiep-vu-khach-san.md, mục 3 "Đối soát G2J" và
 * mục 12). Số từng đơn lấy nguyên từ view `booking_settlement`; ở đây chỉ chia kỳ và cộng.
 * Kỳ chưa khoá (`SettlementLockService`) thì số còn đổi được khi đơn được sửa.
 */
export const G2J_CHANNEL = 'g2j';

const monthMessage = { message: 'Tháng dạng YYYY-MM, năm 2000–2099' };
const halfMessage = { message: 'Kỳ là 1 (ngày 01–15) hoặc 2 (16–cuối tháng)' };

export const g2jSettlementQuerySchema = z.strictObject({
  month: z
    .string(monthMessage)
    .regex(/^20\d{2}-(0[1-9]|1[0-2])$/, monthMessage),
  half: z.enum(['1', '2'], halfMessage).transform((v) => (v === '1' ? 1 : 2)),
});
export type G2jSettlementQuery = z.infer<typeof g2jSettlementQuerySchema>;

/** Hai kỳ mỗi tháng theo ngày check-out: 01–15 và 16–cuối tháng (tính cả hai đầu). */
export function periodBounds(
  month: string,
  half: 1 | 2,
): { from: string; to: string } {
  const [year, mon] = month.split('-').map(Number);
  // Ngày 0 của tháng sau = ngày cuối của tháng này.
  const lastDay = new Date(Date.UTC(year, mon, 0)).getUTCDate();
  return half === 1
    ? { from: `${month}-01`, to: `${month}-15` }
    : {
        from: `${month}-16`,
        to: `${month}-${String(lastDay).padStart(2, '0')}`,
      };
}

/** Trạng thái của view `booking_settlement`. */
export type SettlementState =
  'open' | 'counted' | 'not_counted' | 'needs_review';

/** Một đơn trong kỳ. Không có tên, số điện thoại khách. */
export interface G2jSettlementLine {
  bookingId: string;
  bookingCode: string;
  externalCode: string | null;
  bookingStatus: string;
  nonRefundable: boolean;
  state: SettlementState;
  /** Ngày check-out (giờ ra dự kiến nếu chưa ra hoặc không đến), theo múi giờ khách sạn. */
  settleOn: string;
  /** Gốc hoa hồng = giá thật − khách sạn tự giảm (mục 12). */
  commissionBaseVnd: number | null;
  /** Tiền đơn khách sạn thu (tiền mặt + chuyển khoản), gồm cả chuyển khoản chưa duyệt. */
  hotelCollectedVnd: number;
  /** Thu thêm tại quầy: không tính hoa hồng (câu 13 mục 10 chưa xác nhận). */
  extraCollectedVnd: number;
  commissionVnd: number | null;
  serviceFeeVnd: number | null;
  /** Kênh còn phải trả khách sạn. Âm = khách sạn nợ kênh. */
  channelNetVnd: number | null;
  /** Số khoản chuyển khoản của đơn đang chờ duyệt, chờ duyệt lại, hoặc duyệt không khớp. */
  bankingUnconfirmed: number;
}

/** Dòng như đọc từ database, trước khi thêm cột suy ra. */
export type G2jSettlementRow = G2jSettlementLine;

export interface G2jSettlementTotals {
  /** Số đơn đã vào tổng: `counted` và đủ điều khoản kênh. */
  bookings: number;
  commissionBaseVnd: number;
  /** DEBT của sheet: phần kênh thu hộ = gốc hoa hồng − khách sạn thu. */
  debtVnd: number;
  commissionVnd: number;
  serviceFeeVnd: number;
  /** Công nợ ròng = DEBT − hoa hồng − phí dịch vụ. Âm = khách sạn nợ kênh. */
  channelNetVnd: number;
}

/** Phần để riêng, không cộng vào tổng: người phải xem, không tự đoán. */
export interface G2jSettlementPending {
  /** `needs_review`, hoặc `counted` mà thiếu hoa hồng/phí trong `channel_terms`. */
  needsReview: number;
  /** Còn đang ở (chưa trả phòng) hoặc chưa kết thúc. */
  open: number;
  /** Huỷ đúng hạn, hoặc khách sạn huỷ và không giữ tiền: không tính. */
  notCounted: number;
  /** Tiền thu thêm của các đơn đã vào tổng: chưa tính hoa hồng, chờ câu 13 mục 10. */
  extraNotCommissionedVnd: number;
  /** Đơn đã vào tổng nhưng còn chuyển khoản chưa duyệt hoặc lệch: tổng có thể đổi. */
  bookingsWithUnconfirmedBanking: number;
}

export interface G2jSettlementReport {
  channelCode: typeof G2J_CHANNEL;
  period: { month: string; half: 1 | 2; from: string; to: string };
  /** Kỳ ghi trong `channel_terms` có hiệu lực ngày cuối kỳ. `null` = chưa có điều khoản. */
  termsCycle: string | null;
  totals: G2jSettlementTotals;
  pending: G2jSettlementPending;
  lines: (G2jSettlementLine & { debtVnd: number | null; inTotals: boolean })[];
  notes: string[];
}

/** Đơn vào tổng khi view đã tính đủ công nợ ròng. */
const inTotals = (line: G2jSettlementLine) =>
  line.state === 'counted' && line.channelNetVnd !== null;

/** Cộng từng đơn đã làm tròn (view làm tròn hoa hồng từng booking rồi mới cộng). */
export function summarize(
  rows: G2jSettlementRow[],
): Pick<G2jSettlementReport, 'totals' | 'pending' | 'lines'> {
  const totals: G2jSettlementTotals = {
    bookings: 0,
    commissionBaseVnd: 0,
    debtVnd: 0,
    commissionVnd: 0,
    serviceFeeVnd: 0,
    channelNetVnd: 0,
  };
  const pending: G2jSettlementPending = {
    needsReview: 0,
    open: 0,
    notCounted: 0,
    extraNotCommissionedVnd: 0,
    bookingsWithUnconfirmedBanking: 0,
  };
  const lines = rows.map((row) => {
    const counted = inTotals(row);
    const debtVnd =
      counted && row.commissionBaseVnd !== null
        ? row.commissionBaseVnd - row.hotelCollectedVnd
        : null;
    if (counted) {
      totals.bookings += 1;
      totals.commissionBaseVnd += row.commissionBaseVnd ?? 0;
      totals.debtVnd += debtVnd ?? 0;
      totals.commissionVnd += row.commissionVnd ?? 0;
      totals.serviceFeeVnd += row.serviceFeeVnd ?? 0;
      totals.channelNetVnd += row.channelNetVnd ?? 0;
      pending.extraNotCommissionedVnd += row.extraCollectedVnd;
      if (row.bankingUnconfirmed > 0)
        pending.bookingsWithUnconfirmedBanking += 1;
    } else if (row.state === 'open') {
      pending.open += 1;
    } else if (row.state === 'not_counted') {
      pending.notCounted += 1;
    } else {
      pending.needsReview += 1;
    }
    return { ...row, debtVnd, inTotals: counted };
  });
  return { totals, pending, lines };
}

/** Ghi chú cố định về phần tài liệu chưa rõ, để kế toán biết số nào chưa chắc. */
export function reportNotes(
  pending: G2jSettlementPending,
  termsCycle: string | null,
  locked: boolean,
): string[] {
  const notes = [
    locked
      ? 'Kỳ đã khoá: đơn trong kỳ không sửa được giá, tiền, giờ. Duyệt chuyển khoản vẫn làm được.'
      : 'Kỳ chưa khoá: số có thể đổi khi đơn được sửa giá, thu tiền, sửa giờ hoặc đánh dấu không hoàn tiền.',
    'Chưa tính VAT 8% (mục 12 có nhắc, công thức đối soát mục 3 chưa có).',
  ];
  if (termsCycle !== 'semi_monthly') {
    notes.push(
      'Điều khoản G2J của khách sạn không ghi kỳ nửa tháng (semi_monthly); báo cáo vẫn chia hai kỳ theo mục 3.',
    );
  }
  if (pending.extraNotCommissionedVnd > 0) {
    notes.push(
      'Tiền thu thêm tại quầy chưa tính hoa hồng (câu 13 mục 10 chờ xác nhận).',
    );
  }
  if (pending.bookingsWithUnconfirmedBanking > 0) {
    notes.push(
      'Có đơn còn chuyển khoản chưa duyệt hoặc duyệt lệch: tổng đang tính theo số lễ tân ghi.',
    );
  }
  if (pending.needsReview > 0) {
    notes.push(
      'Đơn "cần xem" không vào tổng: thiếu giá, thiếu điều khoản, không đến hoặc huỷ trễ của đơn thường (câu 14 mục 10), hoặc khách sạn huỷ mà còn giữ tiền khách.',
    );
  }
  if (pending.open > 0) {
    notes.push('Đơn chưa trả phòng không vào tổng.');
  }
  return notes;
}
