import { ConflictException, NotFoundException } from '@nestjs/common';
import pg from 'pg';
import { ChannelService } from './channel.service.js';
import { updateChannelSchema } from './channel.schemas.js';

vi.mock('../platform/lock-platform-actor.js', () => ({
  lockPlatformActor: vi.fn(),
}));

const actor = { id: 'admin-1' } as never;

const view = (over: Record<string, unknown> = {}) => ({
  code: 'g2j',
  name: 'G2J',
  hasExternalCode: true,
  isMessaging: false,
  isActive: true,
  system: false,
  ...over,
});

function setup(queryResults: unknown[][]) {
  const query = vi.fn();
  for (const rows of queryResults) query.mockResolvedValueOnce({ rows });
  const db = {
    query: vi.fn(),
    transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
  };
  const audit = { record: vi.fn().mockResolvedValue(undefined) };
  const service = new ChannelService(db as never, audit as never);
  return { service, db, query, audit };
}

describe('ChannelService.update', () => {
  it('không đổi mã kênh: SQL không đụng cột code, schema từ chối `code`', async () => {
    const { service, query } = setup([[view()], [view({ name: 'G2J mới' })]]);
    await service.update(actor, 'g2j', { name: 'G2J mới' });
    const sql = query.mock.calls[1][0] as string;
    expect(sql).not.toMatch(/SET\s+code/i);
    expect(sql).not.toMatch(/has_external_code\s*=/);
    expect(sql).not.toMatch(/is_messaging\s*=/);
    expect(query.mock.calls[1][1]).toEqual(['g2j', 'G2J mới', null]);
    expect(updateChannelSchema.safeParse({ code: 'khac' }).success).toBe(false);
    expect(
      updateChannelSchema.safeParse({ name: 'x', hasExternalCode: false })
        .success,
    ).toBe(false);
  });

  it('tắt kênh vẫn được, không kiểm tra đơn còn lại; ghi nhật ký giá trị cũ/mới', async () => {
    const { service, query, audit } = setup([
      [view()],
      [view({ isActive: false })],
    ]);
    const result = await service.update(actor, 'g2j', { isActive: false });
    expect(result.isActive).toBe(false);
    expect(query).toHaveBeenCalledTimes(2);
    for (const [sql] of query.mock.calls) {
      expect(sql as string).not.toMatch(/bookings/i);
    }
    expect(audit.record).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        action: 'channel.updated',
        target: { type: 'channel', id: 'g2j' },
        details: { isActiveFrom: true, isActiveTo: false },
      }),
    );
  });

  it('không ghi nhật ký khi không có giá trị nào đổi', async () => {
    const { service, audit } = setup([[view()], [view()]]);
    await service.update(actor, 'g2j', { name: 'G2J' });
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('kênh không có thì 404', async () => {
    const { service, audit } = setup([[]]);
    await expect(
      service.update(actor, 'none', { isActive: false }),
    ).rejects.toBeInstanceOf(NotFoundException);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('tắt kênh hệ thống bị trigger chặn -> 409 channel_required', async () => {
    const { service, query } = setup([
      [view({ code: 'direct', system: true })],
    ]);
    const err = Object.assign(new pg.DatabaseError('x', 0, 'error'), {
      constraint: 'channels_system_active',
    });
    query.mockRejectedValueOnce(err);
    const promise = service.update(actor, 'direct', { isActive: false });
    await expect(promise).rejects.toBeInstanceOf(ConflictException);
    await expect(promise).rejects.toMatchObject({
      response: { errorCode: 'channel_required' },
    });
  });
});

describe('ChannelService.create', () => {
  it('tạo kênh và ghi nhật ký', async () => {
    const { service, query, audit } = setup([[view()]]);
    const created = await service.create(actor, {
      code: 'g2j',
      name: 'G2J',
      hasExternalCode: true,
      isMessaging: false,
    });
    expect(created.code).toBe('g2j');
    expect(query.mock.calls[0][1]).toEqual(['g2j', 'G2J', true, false]);
    expect(audit.record).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ action: 'channel.created' }),
    );
  });

  it('kênh nhắn tin: ghi cờ lúc tạo, nhật ký có cờ', async () => {
    const { service, query, audit } = setup([
      [
        view({
          code: 'tiktok',
          name: 'TikTok',
          hasExternalCode: false,
          isMessaging: true,
        }),
      ],
    ]);
    const created = await service.create(actor, {
      code: 'tiktok',
      name: 'TikTok',
      hasExternalCode: false,
      isMessaging: true,
    });
    expect(created.isMessaging).toBe(true);
    expect(query.mock.calls[0][0]).toMatch(/is_messaging/);
    expect(query.mock.calls[0][1]).toEqual(['tiktok', 'TikTok', false, true]);
    expect(audit.record).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        action: 'channel.created',
        details: { name: 'TikTok', hasExternalCode: false, isMessaging: true },
      }),
    );
  });

  it('trùng mã -> 409 channel_code_taken', async () => {
    const { service, query } = setup([]);
    query.mockRejectedValueOnce(
      Object.assign(new pg.DatabaseError('x', 0, 'error'), {
        constraint: 'channels_pkey',
      }),
    );
    await expect(
      service.create(actor, {
        code: 'g2j',
        name: 'G2J',
        hasExternalCode: false,
        isMessaging: false,
      }),
    ).rejects.toMatchObject({ response: { errorCode: 'channel_code_taken' } });
  });
});

describe('ChannelService.listActive', () => {
  it('chỉ lấy kênh đang bật', async () => {
    const { service, db } = setup([]);
    db.query.mockResolvedValueOnce([]);
    await service.listActive('h1');
    expect(db.query.mock.calls[0][0]).toMatch(/WHERE is_active/);
    expect(db.query.mock.calls[0][0]).toMatch(/is_messaging AS "isMessaging"/);
    expect(db.query.mock.calls[0][1]).toEqual(['h1']);
  });
});
