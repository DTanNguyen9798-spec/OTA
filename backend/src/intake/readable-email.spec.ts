import { htmlToText } from './html-to-text.js';
import { RAW_MAX_BYTES } from './mailbox-reader.js';
import { readableEmail } from './readable-email.js';

// Dữ liệu giả.
const TEXT = 'Khách Giả đặt phòng, giá 300.000 đ';
const b64 = (text: string) => Buffer.from(text).toString('base64');
const qp = (text: string) =>
  [...Buffer.from(text)]
    .map((byte) => `=${byte.toString(16).toUpperCase().padStart(2, '0')}`)
    .join('');
const read = (...lines: string[]) =>
  readableEmail(Buffer.from(lines.join('\r\n')));
const part = (type: string, body: string, ...headers: string[]) => [
  '--b1',
  `Content-Type: ${type}`,
  ...headers,
  '',
  body,
];
const multipart = (kind: string, ...parts: string[][]) => [
  'Subject: Thu',
  `Content-Type: multipart/${kind}; boundary="b1"`,
  '',
  'phần mở đầu bỏ qua',
  ...parts.flat(),
  '--b1--',
  'phần kết bỏ qua',
];

describe('readableEmail: header', () => {
  const subject = (value: string) =>
    read(`Subject: ${value}`, '', 'x').split('\n\n')[0];

  it('giải mã base64, quoted-printable; chỉ giữ header chính', () => {
    expect(
      read(
        'Received: from may-chu',
        `From: =?UTF-8?B?${b64('Kênh Giả')}?= <kenh@example.com>`,
        `Subject: Re: =?utf-8?Q?${qp('Đơn')}_m=E1=BB=9Bi?= 12`,
        '',
        'x',
      ),
    ).toBe('From: Kênh Giả <kenh@example.com>\nSubject: Re: Đơn mới 12\n\nx');
  });

  it('một chữ bị cắt đôi sang hai cụm, dòng gấp', () => {
    const bytes = Buffer.from('Đơn mới');
    const word = (from: number, to?: number) =>
      `=?UTF-8?B?${bytes.subarray(from, to).toString('base64')}?=`;
    expect(subject(`${word(0, 1)}\r\n ${word(1)}`)).toBe('Subject: Đơn mới');
  });

  it('UTF-8 không mã hoá, mã hỏng, bảng mã lạ vẫn đọc', () => {
    expect(subject('Đơn mới')).toBe('Subject: Đơn mới');
    expect(subject('=?UTF-8?B?hỏng')).toBe('Subject: =?UTF-8?B?hỏng');
    expect(subject('=?la-hoac?Q?abc?=')).toBe('Subject: abc');
  });

  it('không cho tiêu đề giả thêm header hay đảo chiều chữ', () => {
    expect(
      subject(`=?UTF-8?B?${b64('a\r\nFrom: gia@example.com\u202Eb')}?=`),
    ).toBe('Subject: a From: gia@example.comb');
  });

  it('quá 20 dòng cùng tên thì bỏ bớt và ghi rõ', () => {
    const lines = read(...Array<string>(23).fill('To: a@x'), '', 'x').split(
      '\n',
    );
    expect(lines.slice(19)).toEqual(['To: a@x', '[đã bỏ 3 dòng To]', '', 'x']);
  });

  it('header rất dài thì cắt', () => {
    expect(subject('a'.repeat(5000))).toBe(`Subject: ${'a'.repeat(2000)}…`);
  });
});

describe('readableEmail: nội dung', () => {
  it('base64 và quoted-printable', () => {
    const lines = b64(TEXT).replace(/(.{20})/g, '$1\r\n');
    const type = 'Content-Type: text/plain; charset=UTF-8';
    expect(
      read('Subject: a', type, 'Content-Transfer-Encoding: base64', '', lines),
    ).toBe(`Subject: a\n\n${TEXT}`);
    expect(
      read(
        'Subject: a',
        type,
        'Content-Transfer-Encoding: Quoted-Printable',
        '',
        `${qp('Khách')} =\r\n${qp('Giả')} 1=3D1 =ZZ`,
      ),
    ).toBe('Subject: a\n\nKhách Giả 1=1 =ZZ');
  });

  it('bảng mã windows-1258 và UTF-8 khai nhầm là iso-8859-1', () => {
    const mail = (charset: string, body: Buffer) =>
      readableEmail(
        Buffer.concat([
          Buffer.from(
            `Subject: a\nContent-Type: text/plain; charset=${charset}\n\n`,
          ),
          body,
        ]),
      );
    // "Việt": ê + dấu nặng rời.
    expect(
      mail('windows-1258', Buffer.from([0x56, 0x69, 0xea, 0xf2, 0x74])),
    ).toBe('Subject: a\n\nViệt');
    expect(mail('iso-8859-1', Buffer.from(TEXT))).toBe(`Subject: a\n\n${TEXT}`);
  });

  it('ưu tiên text/plain dù đứng sau; plain trống thì lấy HTML', () => {
    const html = part('text/html', '<p>bản <b>HTML</b></p>');
    expect(
      read(...multipart('alternative', html, part('text/plain', 'bản chữ'))),
    ).toBe('Subject: Thu\n\nbản chữ\n\n[đã bỏ 1 phần]');
    expect(
      read(...multipart('alternative', part('text/plain', ' '), html)),
    ).toBe('Subject: Thu\n\nbản HTML');
  });

  it('phần lồng nhau, bỏ tệp đính kèm và ảnh', () => {
    const nested = [
      '--b1',
      'Content-Type: multipart/alternative; boundary=b1-trong',
      '',
      '--b1-trong',
      'Content-Type: text/html; charset=utf-8',
      'Content-Transfer-Encoding: base64',
      '',
      b64(`<div>${TEXT}</div>`),
      '--b1-trong--',
    ];
    expect(
      read(
        ...multipart(
          'mixed',
          nested,
          part('image/png', b64('anh')),
          part(
            'text/plain',
            'tệp riêng',
            'Content-Disposition: attachment; filename=a.txt',
          ),
        ),
      ),
    ).toBe(`Subject: Thu\n\n${TEXT}\n\n[đã bỏ 2 phần]`);
  });

  it('thư chuyển tiếp nằm trong thư', () => {
    expect(
      read(
        ...multipart(
          'mixed',
          part('message/rfc822', 'Subject: Trong\r\n\r\nnội dung'),
        ),
      ),
    ).toBe('Subject: Thu\n\nSubject: Trong\n\nnội dung');
  });
});

describe('readableEmail: thư bị cắt hoặc viết sai', () => {
  it('cắt ở byte nào cũng không lỗi, base64 đọc được tới chỗ cắt', () => {
    const mail = Buffer.from(
      multipart(
        'alternative',
        part('text/plain', b64(TEXT), 'Content-Transfer-Encoding: base64'),
        part(
          'text/html',
          `<p>${qp(TEXT)}</p>`,
          'Content-Transfer-Encoding: quoted-printable',
        ),
      ).join('\r\n'),
    );
    for (let end = 0; end <= mail.length; end++) {
      expect(typeof readableEmail(mail.subarray(0, end))).toBe('string');
    }
    const start = mail.indexOf(b64(TEXT));
    expect(readableEmail(mail.subarray(0, start + 16))).toBe(
      'Subject: Thu\n\nKhách Giả',
    );
    // Dấu ngăn bị cắt dở không thành chữ rác.
    const half = mail.indexOf('--b1', start) + 3;
    expect(readableEmail(mail.subarray(0, half))).toBe(
      `Subject: Thu\n\n${TEXT}`,
    );
  });

  it.each([
    ['trống', ''],
    ['không có header quen thuộc', 'ghi chú: a\n\nb'],
    ['không có nội dung', 'Subject: a'],
    ['multipart thiếu boundary', 'Subject: a\nContent-Type: multipart/x\n\nb'],
    ['chỉ có ảnh', 'Subject: a\nContent-Type: image/png\n\nAAAA'],
  ])('không tìm được phần chữ thì trả nguyên thư: %s', (_, raw) => {
    expect(readableEmail(Buffer.from(raw))).toBe(raw);
  });

  it('quá nhiều tầng hoặc quá nhiều phần thì trả nguyên thư', () => {
    let deep = 'Content-Type: text/plain\n\nx';
    for (let i = 0; i < 50; i++) {
      deep = `Content-Type: multipart/mixed; boundary=t${i}\n\n--t${i}\n${deep}\n--t${i}--`;
    }
    deep = `Subject: a\n${deep}`;
    expect(readableEmail(Buffer.from(deep))).toBe(deep);
    const many = `Subject: a\nContent-Type: multipart/mixed; boundary=b\n\n${'--b\n\nx\n'.repeat(1000)}`;
    expect(readableEmail(Buffer.from(many))).toBe(many);
  });

  it('dấu ngăn dài quá 200 thì trả nguyên thư, không tìm lâu', () => {
    const mail = (length: number) => {
      const mark = 'a'.repeat(length);
      return `Subject: a\nContent-Type: multipart/mixed; boundary=${mark}\n\n--${mark}\n\nx`;
    };
    expect(readableEmail(Buffer.from(mail(200)))).toBe('Subject: a\n\nx');
    expect(readableEmail(Buffer.from(mail(201)))).toBe(mail(201));
  });

  it('bỏ ký tự đảo chiều chữ ở nội dung, kể cả khi trả nguyên thư', () => {
    const bidi = '\u061C\u200E\u200F\u202A\u202E\u2066\u2069';
    expect(read(`Subject: a${bidi}b`, '', `c${bidi}d`)).toBe(
      'Subject: ab\n\ncd',
    );
    expect(read(`c${bidi}d`)).toBe('cd');
  });

  // Chạy bình phương ở cỡ này mất hàng chục giây.
  it.each([
    ['<a"', 'text/html'],
    ['<!--', 'text/html'],
    ['<style>', 'text/html'],
    ['<', 'text/html'],
    ['&#', 'text/html'],
    ['&nbsp;', 'text/html'],
    ['<br>', 'text/html'],
    ['= ', 'text/plain'],
    [' ', 'text/plain'],
    ['\r', 'text/plain'],
    ['\n--b', 'multipart/mixed; boundary=b'],
    ['\n--b ', 'multipart/mixed; boundary=b'],
    ['\xf2\xcc', 'text/plain; charset=windows-1258'],
  ])('lặp %j tới cỡ tối đa vẫn nhanh', (unit, type) => {
    for (const head of [
      `Subject: a\nContent-Transfer-Encoding: quoted-printable\nContent-Type: ${type}\n\nx`,
      `Subject: a\nContent-Type: ${type}`,
      'Subject: =?utf-8?q?',
    ]) {
      const raw = Buffer.from(
        (head + unit.repeat(RAW_MAX_BYTES)).slice(0, RAW_MAX_BYTES - 1) + 'x',
        'latin1',
      );
      const start = performance.now();
      readableEmail(raw);
      expect(performance.now() - start).toBeLessThan(2000);
    }
  });
});

describe('htmlToText', () => {
  it('bỏ thẻ, script, style, chú thích; xuống dòng theo khối và ô bảng', () => {
    expect(
      htmlToText(`<html><head><title>t</title><STYLE>p{color:red}</STYLE></head>
        <body><!-- <p>ẩn</p> --><script>alert("<p>1</p>")</script>
        <h1>Đơn   mới</h1><p>Dòng 1<br/>Dòng 2</p>
        <table><tr><td><div>Khách</div></td><td>A</td></tr>
        <tr><td>Giá</td><td>300.000&nbsp;&#273;</td></tr></table></body></html>`),
    ).toBe('Đơn mới\nDòng 1\nDòng 2\nKhách\nA\nGiá\t300.000 đ');
  });

  it('entity chỉ giải mã một lần, entity sai để nguyên', () => {
    expect(
      htmlToText(
        '&Ocirc; ph&ograve;ng &amp;lt;b&gt; &#x1EA3; &la; &#9999999; &#xD800;',
      ),
    ).toBe('Ô phòng &lt;b> ả &la; &#9999999; &#xD800;');
  });

  it('chú thích rỗng đóng ngay, không nuốt phần sau', () => {
    expect(htmlToText('a<!-->b<!--->c<!-- d -->e<!--[if x]><!-->f')).toBe(
      'abcef',
    );
  });

  it('dấu < không phải thẻ thì giữ; thẻ bị cắt thì bỏ', () => {
    expect(htmlToText('1 < 2 <b>x</b><a href="http')).toBe('1 < 2 x');
  });
});
