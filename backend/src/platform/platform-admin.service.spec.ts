import { ConflictException } from '@nestjs/common';
import type { DatabaseService } from '../database/database.service.js';
import { PlatformAdminService } from './platform-admin.service.js';
import type { PlatformAuditService } from './platform-audit.service.js';
import type { PlatformSessionService } from './platform-session.service.js';

function setup(rows: { id: string }[]) {
  const tx = { query: vi.fn().mockResolvedValue({ rows }) };
  const db = {
    transaction: vi.fn((work: (client: typeof tx) => unknown) => work(tx)),
  };
  const audit = { record: vi.fn() };
  const service = new PlatformAdminService(
    db as unknown as DatabaseService,
    {} as PlatformSessionService,
    audit as unknown as PlatformAuditService,
  );
  return { service, tx, audit };
}

describe('PlatformAdminService.createHotel', () => {
  it('tạo khách sạn và ghi nhật ký trong cùng transaction', async () => {
    const { service, tx, audit } = setup([{ id: 'h-1' }]);
    await service.createHotel({ code: 'KSB', name: 'Khách sạn B' });
    expect(tx.query.mock.calls[0][1]).toEqual(['KSB', 'Khách sạn B']);
    expect(audit.record).toHaveBeenCalledWith(tx, {
      actorId: null,
      action: 'hotel.created',
      target: { type: 'hotel', id: 'h-1' },
      details: { source: 'server_command', code: 'KSB', name: 'Khách sạn B' },
    });
  });

  it('trùng mã: báo lỗi, không sửa gì, không ghi nhật ký', async () => {
    const { service, tx, audit } = setup([]);
    await expect(
      service.createHotel({ code: 'KSB', name: 'Khác' }),
    ).rejects.toThrow(new ConflictException('Mã khách sạn KSB đã tồn tại'));
    expect(tx.query).toHaveBeenCalledTimes(1);
    expect(audit.record).not.toHaveBeenCalled();
  });
});
