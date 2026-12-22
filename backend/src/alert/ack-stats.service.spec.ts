import { NotFoundException } from '@nestjs/common';
import { describe, expect, it, vi } from 'vitest';
import type { DatabaseService } from '../database/database.service.js';
import type { StaffUser } from '../staff/staff.types.js';
import { ACK_STATS_SQL } from './ack-stats.js';
import { AckStatsService } from './ack-stats.service.js';

const HOTEL = '00000000-0000-4000-8000-0000000000a1';
const ACTOR = { hotelId: HOTEL } as StaffUser;
const TZ = 'Asia/Ho_Chi_Minh';

function service(hotels: object[], rows: object[] = []) {
  const query = vi.fn((sql: string) =>
    Promise.resolve(sql.includes('FROM hotels') ? hotels : rows),
  );
  const svc = new AckStatsService({ query } as unknown as DatabaseService);
  return { svc, query };
}

describe('AckStatsService.get', () => {
  it('khong thay khach san thi bao khong tim thay, khong chay truy van so do', async () => {
    const { svc, query } = service([]);
    await expect(svc.get(ACTOR, 7)).rejects.toBeInstanceOf(NotFoundException);
    expect(query).toHaveBeenCalledTimes(1);
  });

  it('lay hotelId tu nguoi dang nhap, dung mui gio khach san va so ngay', async () => {
    const { svc, query } = service([{ timezone: TZ }]);
    await svc.get(ACTOR, 14);
    expect(query.mock.calls[0]).toEqual([
      'SELECT timezone FROM hotels WHERE id = $1',
      [HOTEL],
    ]);
    expect(query.mock.calls[1]).toEqual([ACK_STATS_SQL, [HOTEL, TZ, 14]]);
  });

  it('tinh notAcknowledged = orders - nhan dung han - nhan tre', async () => {
    const { svc } = service(
      [{ timezone: TZ }],
      [
        {
          day: '2026-12-20',
          orders: 10,
          acknowledgedInTime: 6,
          acknowledgedLate: 1,
          messages: 2,
        },
      ],
    );
    const view = await svc.get(ACTOR, 1);
    expect(view.daily[0]?.notAcknowledged).toBe(3);
  });

  it('cong tong cac ngay va giu thu tu ngay', async () => {
    const { svc } = service(
      [{ timezone: TZ }],
      [
        {
          day: '2026-12-20',
          orders: 4,
          acknowledgedInTime: 3,
          acknowledgedLate: 0,
          messages: 1,
        },
        {
          day: '2026-12-21',
          orders: 5,
          acknowledgedInTime: 2,
          acknowledgedLate: 2,
          messages: 3,
        },
      ],
    );
    const view = await svc.get(ACTOR, 2);
    expect(view.timezone).toBe(TZ);
    expect(view.daily.map((d) => d.day)).toEqual(['2026-12-20', '2026-12-21']);
    expect(view.totals).toEqual({
      orders: 9,
      acknowledgedInTime: 5,
      acknowledgedLate: 2,
      notAcknowledged: 2,
      messages: 4,
    });
  });

  it('khong co dong nao thi tong bang 0', async () => {
    const { svc } = service([{ timezone: TZ }], []);
    const view = await svc.get(ACTOR, 7);
    expect(view.daily).toEqual([]);
    expect(view.totals).toEqual({
      orders: 0,
      acknowledgedInTime: 0,
      acknowledgedLate: 0,
      notAcknowledged: 0,
      messages: 0,
    });
  });
});
