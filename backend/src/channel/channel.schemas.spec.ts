import {
  channelCodeParamSchema,
  createChannelSchema,
  updateChannelSchema,
} from './channel.schemas.js';

describe('createChannelSchema', () => {
  it('chuẩn hoá tên (NFC, gọn khoảng trắng); mặc định không có mã đơn', () => {
    expect(
      createChannelSchema.parse({ code: 'traveloka', name: '  Trave   loka ' }),
    ).toEqual({
      code: 'traveloka',
      name: 'Trave loka',
      hasExternalCode: false,
    });
    // Chữ tổ hợp (e + dấu mũ, e + dấu nặng + dấu mũ) thành một ký tự.
    const decomposed = 'Ke\u0302nh Vie\u0323\u0302t';
    expect(
      createChannelSchema.parse({ code: 'kv', name: decomposed }).name,
    ).toBe('Kênh Việt');
  });

  it('giá trị biên hợp lệ', () => {
    const code = 'a' + 'b'.repeat(31);
    expect(
      createChannelSchema.parse({
        code,
        name: 'x'.repeat(100),
        hasExternalCode: true,
      }),
    ).toEqual({ code, name: 'x'.repeat(100), hasExternalCode: true });
    expect(createChannelSchema.parse({ code: 'g2', name: 'G' }).code).toBe(
      'g2',
    );
  });

  it.each([
    [{ name: 'X' }],
    [{ code: 'x', name: 'X' }],
    [{ code: 'a' + 'b'.repeat(32), name: 'X' }],
    [{ code: 'Agoda', name: 'X' }],
    [{ code: ' agoda', name: 'X' }],
    [{ code: '1agoda', name: 'X' }],
    [{ code: '_agoda', name: 'X' }],
    [{ code: 'ez-agoda', name: 'X' }],
    [{ code: 'đà_lạt', name: 'X' }],
    [{ code: 'agoda', name: '' }],
    [{ code: 'agoda', name: '   ' }],
    [{ code: 'agoda', name: 'x'.repeat(101) }],
    [{ code: 'agoda', name: 'A\u0000B' }],
    [{ code: 'agoda', name: 1 }],
    [{ code: 'agoda', name: 'Agoda', hasExternalCode: 'true' }],
    [{ code: 'agoda', name: 'Agoda', isActive: false }],
  ])('từ chối %j', (body) => {
    expect(createChannelSchema.safeParse(body).success).toBe(false);
  });
});

describe('updateChannelSchema', () => {
  it('sửa riêng tên hoặc riêng bật/tắt', () => {
    expect(updateChannelSchema.parse({ name: ' G2J  mới ' })).toEqual({
      name: 'G2J mới',
    });
    expect(updateChannelSchema.parse({ isActive: false })).toEqual({
      isActive: false,
    });
  });

  it.each([
    [{}],
    [{ name: ' ' }],
    [{ isActive: null }],
    [{ isActive: 'false' }],
    [{ code: 'moi' }],
    [{ hasExternalCode: true }],
    [{ name: 'X', code: 'moi' }],
  ])('từ chối %j', (body) => {
    expect(updateChannelSchema.safeParse(body).success).toBe(false);
  });
});

describe('channelCodeParamSchema', () => {
  it.each(['direct', 'walk_in', 'ez_agoda', 'x'])('nhận %s', (code) => {
    expect(channelCodeParamSchema.parse(code)).toBe(code);
  });

  it.each(['', 'G2J', 'a'.repeat(33), "g2j' OR 1=1", '../x'])(
    'từ chối %j',
    (code) => {
      expect(channelCodeParamSchema.safeParse(code).success).toBe(false);
    },
  );
});
