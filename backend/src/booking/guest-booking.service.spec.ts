import type { AuditService } from '../audit/audit.service.js';
import type { DatabaseService } from '../database/database.service.js';
import type { BookingService } from './booking.service.js';
import { GuestBookingService } from './guest-booking.service.js';

const device = Buffer.from('may-khach');

const row = (areaName: string | null) => ({
  id: 'b1',
  code: '7K4M2P',
  checkinCode: '482917',
  hotelId: 'h1',
  hotelName: 'Khách sạn Mẫu',
  areaName,
  roomTypeId: 'rt1',
  roomTypeName: 'Phòng đôi',
  stayType: 'hour',
  startsAt: new Date(0),
  endsAt: new Date(0),
  priceVnd: '150000',
  nickname: 'Mây',
  status: 'confirmed',
  stayStatus: 'reserved',
});

function setup(rows: ReturnType<typeof row>[]) {
  const query = vi.fn().mockResolvedValue(rows);
  const service = new GuestBookingService(
    { query } as unknown as DatabaseService,
    {} as AuditService,
    {} as BookingService,
  );
  return { service, query };
}

describe('GuestBookingService.list', () => {
  it('tra ten khu vuc cua khach san, doc qua LEFT JOIN areas', async () => {
    const { service, query } = setup([row('Quận 1')]);
    const [view] = await service.list(device);
    expect(view.areaName).toBe('Quận 1');
    expect(view.priceVnd).toBe(150000);
    const sql = query.mock.calls[0][0] as string;
    expect(sql).toMatch(/LEFT JOIN areas a ON a\.id = h\.area_id/);
    expect(sql).toMatch(/a\.name AS "areaName"/);
  });

  it('khach san chua gan khu vuc thi areaName la null, don van hien', async () => {
    const { service } = setup([row(null)]);
    const list = await service.list(device);
    expect(list).toHaveLength(1);
    expect(list[0].areaName).toBeNull();
  });
});
