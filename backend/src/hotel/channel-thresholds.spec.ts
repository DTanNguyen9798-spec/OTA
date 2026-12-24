import { ForbiddenException } from '@nestjs/common';
import { lockActor } from '../staff/lock-actor.js';
import type { StaffUser } from '../staff/staff.types.js';
import { updateChannelThresholdSchema } from './channel-thresholds.js';
import { ChannelThresholdsService } from './channel-thresholds.service.js';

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
const row = (threshold: number | null) => ({
  channelCode: 'g2j',
  channelName: 'G2J',
  threshold,
});

function setup(found: unknown[]) {
  const query = vi.fn((sql: string) =>
    Promise.resolve({ rows: sql.includes('FROM channels') ? found : [] }),
  );
  const db = {
    query: vi.fn().mockResolvedValue([]),
    transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
  };
  const audit = { record: vi.fn().mockResolvedValue(undefined) };
  const service = new ChannelThresholdsService(db as never, audit as never);
  return { service, db, query, audit };
}

describe('ChannelThresholdsService.update', () => {
  it('khoá trước khi đọc, lưu rồi ghi nhật ký giá trị cũ và mới', async () => {
    const { service, query, audit } = setup([row(null)]);
    expect(await service.update(actor, 'g2j', { threshold: 2 })).toEqual(
      row(2),
    );
    const sql = query.mock.calls.map(([text]) => text);
    expect(sql[0]).toContain('FOR NO KEY UPDATE');
    expect(sql[1]).toContain('FROM channels');
    expect(sql[2]).toContain('INSERT INTO hotel_channel_thresholds');
    expect(audit.record).toHaveBeenCalledWith(expect.anything(), {
      hotelId: 'h1',
      actorId: 's1',
      action: 'hotel.channel_threshold_updated',
      target: { type: 'hotel', id: 'h1' },
      details: { channelCode: 'g2j', thresholdFrom: null, thresholdTo: 2 },
    });
  });

  it('vừa bị hạ vai trò: 403, chưa chạm gì', async () => {
    vi.mocked(lockActor).mockResolvedValue({ ...actor, role: 'receptionist' });
    const { service, query, audit } = setup([row(null)]);
    await expect(
      service.update(actor, 'g2j', { threshold: 2 }),
    ).rejects.toBeInstanceOf(ForbiddenException);
    expect(query).not.toHaveBeenCalled();
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('null thì xoá ngưỡng, có nhật ký', async () => {
    const { service, query, audit } = setup([row(0)]);
    expect(await service.update(actor, 'g2j', { threshold: null })).toEqual(
      row(null),
    );
    expect(query.mock.calls[2][0]).toContain(
      'DELETE FROM hotel_channel_thresholds',
    );
    expect(audit.record).toHaveBeenCalledOnce();
  });

  it.each([null, 0, 3])('không đổi (%s) thì không ghi gì', async (value) => {
    const { service, query, audit } = setup([row(value)]);
    await service.update(actor, 'g2j', { threshold: value });
    expect(query).toHaveBeenCalledTimes(2);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('kênh không áp dụng thì 404 channel_not_found', async () => {
    const { service, audit } = setup([]);
    await expect(
      service.update(actor, 'la', { threshold: 1 }),
    ).rejects.toMatchObject({
      status: 404,
      response: { errorCode: 'channel_not_found' },
    });
    expect(audit.record).not.toHaveBeenCalled();
  });
});

describe('ChannelThresholdsService.closeAlerts', () => {
  it('chỉ một câu đọc, không mở transaction', async () => {
    const { service, db } = setup([]);
    expect(await service.closeAlerts(actor)).toEqual([]);
    expect(db.query).toHaveBeenCalledOnce();
    expect(db.query.mock.calls[0][0]).not.toMatch(/\b(INSERT|UPDATE|DELETE)\b/);
    expect(db.transaction).not.toHaveBeenCalled();
  });
});

describe('updateChannelThresholdSchema', () => {
  it('nhận số nguyên 0..1000 hoặc null, bắt buộc có threshold', () => {
    const ok = (v: unknown) =>
      updateChannelThresholdSchema.safeParse(v).success;
    for (const threshold of [0, 1, 1000, null]) {
      expect(ok({ threshold })).toBe(true);
    }
    for (const v of [
      {},
      { threshold: -1 },
      { threshold: 1001 },
      { threshold: 1.5 },
      { threshold: '1' },
      { threshold: 1, hotelId: 'x' },
    ]) {
      expect(ok(v)).toBe(false);
    }
  });
});
