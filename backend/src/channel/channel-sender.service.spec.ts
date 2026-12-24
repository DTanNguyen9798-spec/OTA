import { BadRequestException } from '@nestjs/common';
import { ChannelSenderService } from './channel-sender.service.js';

vi.mock('../platform/lock-platform-actor.js', () => ({
  lockPlatformActor: vi.fn(),
}));

const actor = { id: 'admin-1' } as never;
const input = {
  channelCode: 'g2j',
  address: 'booking@kenh.example',
  dkimDomain: 'kenh.example',
};

function setup() {
  const query = vi.fn();
  const db = {
    transaction: vi.fn((work: (tx: unknown) => unknown) => work({ query })),
  };
  const audit = { record: vi.fn().mockResolvedValue(undefined) };
  const service = new ChannelSenderService(db as never, audit as never);
  return { service, db, query, audit };
}

describe('ChannelSenderService.create', () => {
  it.each(['direct', 'walk_in'])(
    'từ chối kênh %s, không ghi gì',
    (channelCode) => {
      const { service, db, audit } = setup();
      expect(() => service.create(actor, { ...input, channelCode })).toThrow(
        BadRequestException,
      );
      expect(db.transaction).not.toHaveBeenCalled();
      expect(audit.record).not.toHaveBeenCalled();
    },
  );

  it('kênh nhận đơn qua email vẫn khai được, có ghi nhật ký', async () => {
    const { service, query, audit } = setup();
    const row = { id: 's1', ...input };
    query
      .mockResolvedValueOnce({ rows: [{ id: 's1' }] })
      .mockResolvedValueOnce({ rows: [row] });
    await expect(service.create(actor, input)).resolves.toEqual(row);
    expect(query.mock.calls[0][1]).toEqual([
      'g2j',
      'booking@kenh.example',
      'kenh.example',
    ]);
    expect(audit.record).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ action: 'channel_sender.created' }),
    );
  });
});

describe('ChannelSenderService.update', () => {
  function setupRow(channelCode: string, isActive: boolean) {
    const ctx = setup();
    const row = { id: 's1', ...input, channelCode, isActive };
    ctx.query.mockImplementation((sql: string) =>
      Promise.resolve({ rowCount: 1, rows: sql.includes('JOIN') ? [row] : [] }),
    );
    const updates = () =>
      ctx.query.mock.calls.filter(([sql]) =>
        (sql as string).startsWith('UPDATE'),
      );
    return { ...ctx, updates };
  }

  describe.each(['direct', 'walk_in'])('dòng cũ của kênh %s', (channelCode) => {
    it.each([
      ['bật lại', false, { isActive: true }],
      ['đổi tên miền', true, { dkimDomain: 'khac.example' }],
      [
        'tắt kèm đổi tên miền',
        true,
        { isActive: false, dkimDomain: 'khac.example' },
      ],
    ])('%s: từ chối, không ghi gì', async (_name, isActive, change) => {
      const { service, updates, audit } = setupRow(channelCode, isActive);
      await expect(service.update(actor, 's1', change)).rejects.toThrow(
        BadRequestException,
      );
      expect(updates()).toEqual([]);
      expect(audit.record).not.toHaveBeenCalled();
    });

    it('vẫn tắt được, có ghi nhật ký', async () => {
      const { service, updates, audit } = setupRow(channelCode, true);
      await service.update(actor, 's1', { isActive: false });
      expect(updates()).toHaveLength(1);
      expect(audit.record).toHaveBeenCalledOnce();
    });
  });

  it('kênh nhận đơn qua email vẫn bật lại được', async () => {
    const { service, updates, audit } = setupRow('g2j', false);
    await service.update(actor, 's1', { isActive: true });
    expect(updates()).toHaveLength(1);
    expect(audit.record).toHaveBeenCalledOnce();
  });
});
