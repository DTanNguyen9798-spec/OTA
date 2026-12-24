import { BadRequestException } from '@nestjs/common';
import { ChannelSenderService } from './channel-sender.service.js';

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
