import { describe, expect, it, vi } from 'vitest';
import type { AuditService } from '../audit/audit.service.js';
import type { DatabaseService } from '../database/database.service.js';
import type { BookingService } from './booking.service.js';
import { GuestBookingService } from './guest-booking.service.js';

const ROW = {
  id: '00000000-0000-4000-8000-000000000001',
  code: '7K4M2P',
  checkinCode: '123456',
  hotelId: '00000000-0000-4000-8000-000000000002',
  hotelName: 'Khach san mau',
  roomTypeId: '00000000-0000-4000-8000-000000000003',
  roomTypeName: 'Phong doi',
  stayType: 'hour',
  startsAt: new Date('2026-12-18T05:00:00Z'),
  endsAt: new Date('2026-12-18T07:00:00Z'),
  priceVnd: '250000',
  nickname: null,
  status: 'confirmed',
  stayStatus: 'reserved',
};

function service(rows: object[]) {
  const query = vi.fn().mockResolvedValue(rows);
  const svc = new GuestBookingService(
    { query } as unknown as DatabaseService,
    {} as AuditService,
    {} as BookingService,
  );
  return { svc, query };
}

describe('GuestBookingService: khu vuc trong don cua khach', () => {
  it('lay ten khu vuc cua khach san bang LEFT JOIN areas', async () => {
    const { svc, query } = service([{ ...ROW, areaName: 'Quan 1' }]);
    const [view] = await svc.list(Buffer.from('may'));
    expect(view.areaName).toBe('Quan 1');
    expect(view.priceVnd).toBe(250000);
    const sql = query.mock.calls[0][0] as string;
    expect(sql).toContain('a.name AS "areaName"');
    expect(sql).toMatch(/LEFT JOIN areas a ON a\.id = h\.area_id/);
  });

  it('lay dia chi, toa do va so dien thoai cua khach san', async () => {
    const place = {
      hotelAddress: '1 Duong Mau',
      hotelLat: 10.5,
      hotelLng: 106.5,
      hotelPhone: '02800000011',
    };
    const { svc, query } = service([{ ...ROW, ...place }]);
    const [view] = await svc.list(Buffer.from('may'));
    expect(view).toMatchObject(place);
    expect(query.mock.calls[0][0]).toContain('h.address AS "hotelAddress"');
    expect(query.mock.calls[0][0]).toContain('h.phone AS "hotelPhone"');
  });

  it('khach san chua gan khu vuc thi areaName la null, van tra don', async () => {
    const { svc } = service([{ ...ROW, areaName: null }]);
    const [view] = await svc.list(Buffer.from('may'));
    expect(view.areaName).toBeNull();
    expect(view.code).toBe('7K4M2P');
  });
});
