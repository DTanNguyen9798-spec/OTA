import {
  BadRequestException,
  ForbiddenException,
  NotFoundException,
} from '@nestjs/common';
import { lockActor } from '../staff/lock-actor.js';
import type { StaffUser } from '../staff/staff.types.js';
import { updateNonRefundableChannelSchema } from './non-refundable-channels.js';
import { NonRefundableChannelsService } from './non-refundable-channels.service.js';

vi.mock('../staff/lock-actor.js', () => ({ lockActor: vi.fn() }));
beforeEach(() => {
  // Mặc định quyền không đổi trong lúc chờ khoá.
  vi.mocked(lockActor)
    .mockReset()
    .mockImplementation((_tx, user) =>
      Promise.resolve({ ...user, role: 'owner' }),
    );
});

const actor = { id: 's1', hotelId: 'h1' } as StaffUser;
const g2j = { code: 'g2j', name: 'G2J', isActive: true, enabled: true };

function setup(found: unknown[]) {
  const query = vi.fn((sql: string) =>
    Promise.resolve({ rows: sql.includes('FROM channels') ? found : [] }),
  );
  const db = {
    query: vi.fn(),
    transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
  };
  const audit = { record: vi.fn().mockResolvedValue(undefined) };
  const service = new NonRefundableChannelsService(db as never, audit as never);
  return { service, db, query, audit };
}

describe('NonRefundableChannelsService.update', () => {
  it('khoá trước khi đọc, lưu rồi ghi nhật ký giá trị cũ và mới', async () => {
    const { service, query, audit } = setup([g2j]);
    expect(await service.update(actor, 'g2j', { enabled: false })).toEqual({
      ...g2j,
      enabled: false,
    });
    const sql = query.mock.calls.map(([text]) => text);
    expect(sql[0]).toContain('pg_advisory_xact_lock(');
    expect(sql[1]).toContain('FROM channels');
    expect(sql[2]).toContain('INSERT INTO hotel_non_refundable_channels');
    expect(audit.record).toHaveBeenCalledWith(expect.anything(), {
      hotelId: 'h1',
      actorId: 's1',
      action: 'hotel.non_refundable_channel_updated',
      target: { type: 'hotel', id: 'h1' },
      details: { channelCode: 'g2j', enabledFrom: true, enabledTo: false },
    });
  });

  it('vừa bị hạ vai trò: 403, chưa chạm gì', async () => {
    vi.mocked(lockActor).mockResolvedValue({ ...actor, role: 'manager' });
    const { service, query, audit } = setup([g2j]);
    await expect(
      service.update(actor, 'g2j', { enabled: false }),
    ).rejects.toBeInstanceOf(ForbiddenException);
    expect(query).not.toHaveBeenCalled();
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('không đổi thì không ghi gì', async () => {
    const { service, query, audit } = setup([g2j]);
    expect(await service.update(actor, 'g2j', { enabled: true })).toEqual(g2j);
    expect(query).toHaveBeenCalledTimes(2);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('direct, walk_in bị từ chối; kênh không có thì 404', async () => {
    const { service, db } = setup([]);
    for (const code of ['direct', 'walk_in']) {
      expect(() => service.update(actor, code, { enabled: true })).toThrow(
        BadRequestException,
      );
    }
    expect(db.transaction).not.toHaveBeenCalled();
    await expect(
      service.update(actor, 'la', { enabled: false }),
    ).rejects.toBeInstanceOf(NotFoundException);
  });
});

describe('updateNonRefundableChannelSchema', () => {
  it('chỉ nhận enabled là boolean', () => {
    const ok = (v: unknown) =>
      updateNonRefundableChannelSchema.safeParse(v).success;
    expect(ok({ enabled: false })).toBe(true);
    for (const v of [
      {},
      { enabled: 'true' },
      { enabled: true, hotelId: 'x' },
    ]) {
      expect(ok(v)).toBe(false);
    }
  });
});
