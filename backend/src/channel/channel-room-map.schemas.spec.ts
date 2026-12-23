import {
  createChannelRoomMapSchema,
  normalizeExternalRoomName,
  updateChannelRoomMapSchema,
} from './channel-room-map.schemas.js';

const valid = {
  channelCode: 'g2j',
  externalName: 'Phòng Standard',
  roomTypeCode: 'STANDARD',
};

describe('createChannelRoomMapSchema', () => {
  it('gọn khoảng trắng và đưa tên về NFC', () => {
    const parsed = createChannelRoomMapSchema.parse({
      ...valid,
      externalName: `  ${'Phòng'.normalize('NFD')} \u00a0\n Standard `,
    });
    expect(parsed).toEqual(valid);
    expect(normalizeExternalRoomName(parsed.externalName)).toBe(
      parsed.externalName,
    );
  });

  it.each([
    ['tên trống', { externalName: '   ' }],
    ['tên quá dài', { externalName: 'a'.repeat(201) }],
    ['tên có ký tự điều khiển', { externalName: 'a\u0000b' }],
    ['mã kênh sai', { channelCode: 'G2J' }],
    ['mã hạng phòng sai', { roomTypeCode: 'standard' }],
    ['thiếu hạng phòng', { roomTypeCode: undefined }],
    ['trường lạ', { hotelId: 'x' }],
  ])('từ chối %s', (_, change) => {
    expect(
      createChannelRoomMapSchema.safeParse({ ...valid, ...change }).success,
    ).toBe(false);
  });
});

describe('updateChannelRoomMapSchema', () => {
  it('chỉ nhận mã hạng phòng', () => {
    expect(updateChannelRoomMapSchema.parse({ roomTypeCode: 'VIP' })).toEqual({
      roomTypeCode: 'VIP',
    });
    for (const body of [{}, { roomTypeCode: 'VIP', externalName: 'x' }]) {
      expect(updateChannelRoomMapSchema.safeParse(body).success).toBe(false);
    }
  });
});
