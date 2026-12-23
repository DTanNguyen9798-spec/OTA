import {
  createChannelSenderSchema,
  updateChannelSenderSchema,
} from './channel-sender.schemas.js';

const valid = {
  channelCode: 'g2j',
  address: 'booking@kenh.example',
  dkimDomain: 'kenh.example',
};

describe('createChannelSenderSchema', () => {
  it('cắt khoảng trắng và đưa về chữ thường', () => {
    expect(
      createChannelSenderSchema.parse({
        ...valid,
        address: '  Booking@Kenh.Example ',
        dkimDomain: ' KENH.example ',
      }),
    ).toEqual(valid);
  });

  it.each([
    ['địa chỉ trống', { address: ' ' }],
    ['địa chỉ thiếu @', { address: 'kenh.example' }],
    ['địa chỉ kèm tên hiển thị', { address: 'G2J <booking@kenh.example>' }],
    ['hai địa chỉ', { address: 'a@kenh.example,b@kenh.example' }],
    ['địa chỉ chung cả tên miền', { address: '@kenh.example' }],
    ['địa chỉ có xuống dòng', { address: 'a@kenh.example\nb' }],
    ['địa chỉ có chữ có dấu', { address: 'đặt@kenh.example' }],
    ['địa chỉ quá dài', { address: `a@${'b'.repeat(60)}.`.repeat(5) }],
    ['tên miền không có dấu chấm', { dkimDomain: 'com' }],
    ['tên miền có ký tự đại diện', { dkimDomain: '*.kenh.example' }],
    ['tên miền có @', { dkimDomain: '@kenh.example' }],
    ['tên miền kết thúc bằng dấu chấm', { dkimDomain: 'kenh.example.' }],
    ['thiếu tên miền', { dkimDomain: undefined }],
    ['mã kênh sai', { channelCode: 'G2J' }],
    ['trường lạ', { hotelCode: 'KSA' }],
  ])('từ chối %s', (_, change) => {
    expect(
      createChannelSenderSchema.safeParse({ ...valid, ...change }).success,
    ).toBe(false);
  });
});

describe('updateChannelSenderSchema', () => {
  it('nhận tên miền, trạng thái; không nhận kênh, địa chỉ hay body rỗng', () => {
    expect(updateChannelSenderSchema.parse({ isActive: false })).toEqual({
      isActive: false,
    });
    expect(updateChannelSenderSchema.parse({ dkimDomain: 'A.VN' })).toEqual({
      dkimDomain: 'a.vn',
    });
    for (const body of [
      {},
      { address: 'a@b.vn' },
      { channelCode: 'g2j' },
      { isActive: 'false' },
    ]) {
      expect(updateChannelSenderSchema.safeParse(body).success).toBe(false);
    }
  });
});
