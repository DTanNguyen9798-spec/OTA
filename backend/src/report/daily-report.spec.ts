import { BadRequestException } from '@nestjs/common';
import { describe, expect, it, vi } from 'vitest';
import type { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import {
  type DailyReportDbRow,
  dailyReportQuerySchema,
  toDailyReport,
} from './daily-report.js';
import { DailyReportService } from './daily-report.service.js';

const row: DailyReportDbRow = {
  checkedIn: 3,
  checkedOut: 2,
  cashReceived: 500_000,
  cashReduced: 50_000,
  bankingReceived: 300_000,
  bankingReduced: 20_000,
  bankingUnconfirmed: 100_000,
  cancelled: 1,
  noShow: 4,
  pendingReviews: 5,
};
const actor = { hotelId: 'h1' } as StaffUser;

describe('dailyReportQuerySchema', () => {
  it.each([
    ['2026-12-24', true],
    ['2028-02-29', true],
    ['2026-02-29', false],
    ['1999-12-31', false],
    ['24/12/2026', false],
    [undefined, false],
  ])('%s -> %s', (date, ok) => {
    expect(dailyReportQuerySchema.safeParse({ date }).success).toBe(ok);
  });

  it('không nhận tham số lạ', () => {
    expect(
      dailyReportQuerySchema.safeParse({ date: '2026-12-24', hotelId: 'x' })
        .success,
    ).toBe(false);
  });
});

it('tách tiền theo hình thức, không có tổng chung', () => {
  expect(toDailyReport('2026-12-23', '2026-12-24', row)).toEqual({
    date: '2026-12-23',
    today: '2026-12-24',
    stays: { checkedIn: 3, checkedOut: 2 },
    money: {
      cash: { receivedVnd: 500_000, reducedVnd: 50_000 },
      banking: {
        receivedVnd: 300_000,
        reducedVnd: 20_000,
        unconfirmedVnd: 100_000,
      },
    },
    bookings: { cancelled: 1, noShow: 4 },
    now: { pendingReviews: 5 },
  });
});

describe('DailyReportService', () => {
  const setup = () => {
    const query = vi
      .fn()
      .mockResolvedValueOnce([
        { today: '2026-12-24', timezone: 'Asia/Ho_Chi_Minh' },
      ])
      .mockResolvedValueOnce([row]);
    const db = { query } as unknown as DatabaseService;
    return { query, service: new DailyReportService(db) };
  };

  it('chặn ngày mai theo giờ khách sạn, không chạy báo cáo', async () => {
    const { query, service } = setup();
    await expect(service.report(actor, { date: '2026-12-25' })).rejects.toThrow(
      BadRequestException,
    );
    expect(query).toHaveBeenCalledTimes(1);
  });

  it('nhận hôm nay, dùng múi giờ và khách sạn của người gọi', async () => {
    const { query, service } = setup();
    await service.report(actor, { date: '2026-12-24' });
    expect(query.mock.calls[1][1]).toEqual([
      'h1',
      '2026-12-24',
      'Asia/Ho_Chi_Minh',
    ]);
  });
});
