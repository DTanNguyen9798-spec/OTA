import { ConflictException } from '@nestjs/common';
import type { DatabaseService } from '../database/database.service.js';
import { HotelProvisionService } from './hotel-provision.service.js';
import type { PlatformAuditService } from './platform-audit.service.js';
import { createHotelSchema } from './platform.schemas.js';

const setup = (inserted: { id: string }[]) => {
  const query = vi.fn().mockResolvedValue({ rows: inserted });
  const tx = { query };
  const db = {
    transaction: vi.fn((work: (t: typeof tx) => Promise<unknown>) => work(tx)),
  };
  const audit = { record: vi.fn().mockResolvedValue(undefined) };
  const service = new HotelProvisionService(
    db as unknown as DatabaseService,
    audit as unknown as PlatformAuditService,
  );
  return { service, tx, query, audit };
};

describe('HotelProvisionService', () => {
  it('chỉ thêm một dòng hotels và ghi nhật ký trong cùng transaction', async () => {
    const { service, tx, query, audit } = setup([{ id: 'h-1' }]);
    await expect(
      service.create({ code: 'KSA', name: 'Khách sạn A' }),
    ).resolves.toEqual({ id: 'h-1' });
    expect(query).toHaveBeenCalledTimes(1);
    expect(query.mock.calls[0][0]).toContain('INSERT INTO hotels');
    expect(query.mock.calls[0][1]).toEqual(['KSA', 'Khách sạn A']);
    expect(audit.record).toHaveBeenCalledWith(tx, {
      actorId: null,
      action: 'hotel.created',
      target: { type: 'hotel', id: 'h-1' },
      details: { source: 'server_command', code: 'KSA', name: 'Khách sạn A' },
    });
  });

  it('mã đã có: báo lỗi, không ghi đè, không ghi nhật ký', async () => {
    const { service, query, audit } = setup([]);
    await expect(
      service.create({ code: 'KSA', name: 'Khách sạn B' }),
    ).rejects.toBeInstanceOf(ConflictException);
    expect(query.mock.calls[0][0]).toContain('DO NOTHING');
    expect(query).toHaveBeenCalledTimes(1);
    expect(audit.record).not.toHaveBeenCalled();
  });
});

describe('createHotelSchema', () => {
  it('mã viết hoa, tên bỏ khoảng trắng thừa', () => {
    expect(
      createHotelSchema.parse({ code: ' ksa ', name: ' Khách sạn A ' }),
    ).toEqual({ code: 'KSA', name: 'Khách sạn A' });
  });

  it.each([
    [{}],
    [{ code: 'KSA' }],
    [{ code: 'K', name: 'A' }],
    [{ code: '1KS', name: 'A' }],
    [{ code: 'KS-A', name: 'A' }],
    [{ code: 'KSA', name: '  ' }],
  ])('từ chối %j', (input) => {
    expect(createHotelSchema.safeParse(input).success).toBe(false);
  });
});
