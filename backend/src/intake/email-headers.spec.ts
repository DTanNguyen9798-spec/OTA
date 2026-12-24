import {
  hotelCode,
  messageKey,
  parseHeaders,
  senderAddress,
} from './email-headers.js';

const MAILBOX = 'he.thong@gmail.com';
const parse = (...lines: string[]) =>
  parseHeaders(Buffer.from(`${lines.join('\r\n')}\r\n\r\n`));
const code = (...lines: string[]) => hotelCode(parse(...lines), MAILBOX);

describe('parseHeaders', () => {
  it('nối dòng gấp, giữ thứ tự, bỏ dòng hỏng', () => {
    expect(parse('To: a@b.vn,', '\tc@d.vn', 'dong hong', 'TO: e@f.vn')).toEqual(
      [
        { name: 'to', value: 'a@b.vn, c@d.vn' },
        { name: 'to', value: 'e@f.vn' },
      ],
    );
  });
});

describe('hotelCode', () => {
  it('lấy mã sau dấu cộng, không phân biệt hoa thường, bỏ qua dấu chấm của Gmail', () => {
    const mau = { kind: 'code', code: 'MAU' };
    expect(code('Delivered-To: he.thong+MAU@gmail.com')).toEqual(mau);
    expect(code('Delivered-To: hethong+mau@googlemail.com')).toEqual(mau);
    expect(code('To: "Kênh" <He.Thong+Mau@Gmail.com>')).toEqual(mau);
  });

  it('tin Delivered-To trên cùng trước To và Delivered-To bên dưới', () => {
    expect(
      code(
        'Delivered-To: he.thong+MAU@gmail.com',
        'Delivered-To: he.thong+KHAC@gmail.com',
        'To: he.thong+KHAC@gmail.com',
      ),
    ).toEqual({ kind: 'code', code: 'MAU' });
  });

  it('To có hai mã khác nhau thì không đoán', () => {
    expect(code('To: he.thong+KSA@gmail.com, he.thong+KSB@gmail.com')).toEqual({
      kind: 'ambiguous',
    });
  });

  it('địa chỉ khác, thiếu mã hoặc mã sai dạng thì không có mã', () => {
    for (const address of [
      'he.thong@gmail.com',
      'he.thong+@gmail.com',
      'he.thong+0901234567@gmail.com',
      'nguoi.khac+MAU@gmail.com',
      'he.thong+MAU@example.com',
    ]) {
      expect(code(`To: ${address}`)).toEqual({ kind: 'none' });
    }
    expect(code('From: he.thong+MAU@gmail.com')).toEqual({ kind: 'none' });
  });
});

describe('senderAddress', () => {
  it('chỉ lấy địa chỉ thật, không lấy tên hiển thị', () => {
    expect(senderAddress(parse('From: Kenh Mau <Kenh@Example.com>'))).toBe(
      'kenh@example.com',
    );
    expect(senderAddress(parse('From: "that@kenh.vn" <gia@example.com>'))).toBe(
      'gia@example.com',
    );
    expect(senderAddress(parse('From: kenh@example.com'))).toBe(
      'kenh@example.com',
    );
  });

  it('địa chỉ giả đặt trong tên hiển thị không lọt ra', () => {
    for (const from of [
      '"dat@kenh.vn" <gia@example.com> (G2J)',
      '"dat@kenh.vn" <gia@example.com>,',
      '"dat@kenh.vn" <gia@example.com>;',
      '"G2J \\" <dat@kenh.vn>" <gia@example.com>',
      '(dat@kenh.vn (<dat@kenh.vn>)) gia@example.com',
      'gia@example.com (dat@kenh.vn)',
      'dat@kenh.vn <gia@example.com>',
      'Kenh Mau\r\n <gia@example.com>\r\n (G2J)',
    ]) {
      expect(senderAddress(parse(`From: ${from}`)), from).toBe(
        'gia@example.com',
      );
    }
  });

  it('nhiều địa chỉ khác nhau thì không đoán', () => {
    for (const lines of [
      ['From: <dat@kenh.vn> <gia@example.com>'],
      ['From: dat@kenh.vn, gia@example.com'],
      ['From: dat@kenh.vn', 'From: gia@example.com'],
      ['From: gia@example.com, Kenh <dat@kenh.vn>'],
      ['From: <dat@kenh.vn>, gia@example.com'],
    ]) {
      expect(senderAddress(parse(...lines))).toBeNull();
    }
    expect(senderAddress(parse('From: <a@b.vn>, <A@b.vn>'))).toBe('a@b.vn');
  });

  it('không đọc được thì null', () => {
    for (const line of ['From: Khong dia chi', 'From: ', 'To: a@b.vn']) {
      expect(senderAddress(parse(line))).toBeNull();
    }
    for (const from of [
      'khách@example.com',
      'khàch@example.com',
      '<dat@kenh.vn@example.com>',
      '<<dat@kenh.vn>gia@example.com>',
      '<dat@kenh.vn',
      'dat@kenh.vn <"gia@example.com">',
      'dat@kenh.vn <>',
      'dat@kenh.vn, <>',
      'dat@kenh.vn, <"gia@example.com">',
      'dat@kenh.vn "<gia@example.com>',
      'dat@kenh.vn (<gia@example.com>',
      `${'a'.repeat(120)}@${'b'.repeat(200)}`,
    ]) {
      expect(senderAddress(parse(`From: ${from}`)), from).toBeNull();
    }
    expect(senderAddress(parse('From: Kenh <VN>, HCM <a@b.vn>'))).toBe(
      'a@b.vn',
    );
  });

  it('header dài cố ý không làm treo máy chủ', () => {
    const started = Date.now();
    expect(senderAddress(parse(`From: ${'a'.repeat(1_000_000)}`))).toBeNull();
    for (const char of ['"', '(', '<', '\\', '@', ',', ' ', '<>']) {
      expect(senderAddress(parse(`From: ${char.repeat(9_000)}`))).toBeNull();
    }
    expect(code(`To: ${'a+'.repeat(500_000)}`)).toEqual({ kind: 'none' });
    expect(Date.now() - started).toBeLessThan(2_000);
  });
});

describe('messageKey', () => {
  it('giữ nguyên mã hợp lệ', () => {
    expect(messageKey(parse('Message-ID: <1@kenh.vn>'), 'x')).toBe(
      '<1@kenh.vn>',
    );
  });

  it('thiếu mã thì theo UID, mã lạ thì băm chính mã đó', () => {
    const none = parse('To: a@b.vn');
    expect(messageKey(none, 'hop:1')).toMatch(/^sha256:[0-9a-f]{64}$/);
    expect(messageKey(none, 'hop:1')).not.toBe(messageKey(none, 'hop:2'));
    for (const id of [`<${'a'.repeat(600)}@x>`, '<a b@x>', '<a\u0000@x>']) {
      const headers = parse(`Message-ID: ${id}`);
      expect(messageKey(headers, 'hop:1')).toMatch(/^sha256:/);
      expect(messageKey(headers, 'hop:1')).toBe(messageKey(headers, 'hop:2'));
    }
  });
});
