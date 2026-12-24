// Tên entity của U+00A0 đến U+00FF, đúng thứ tự. Thư tiếng Việt hay viết `&ocirc;`, `&agrave;`.
const LATIN1 =
  `nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr
  deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest
  Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml
  ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig
  agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml
  eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml`.split(
    /\s+/,
  );
const ENTITIES = new Map<string, string>([
  ...LATIN1.map((name, i): [string, string] => [
    name,
    String.fromCharCode(0xa0 + i),
  ]),
  ['amp', '&'],
  ['lt', '<'],
  ['gt', '>'],
  ['quot', '"'],
  ['apos', "'"],
  ['ndash', '–'],
  ['mdash', '—'],
  ['lsquo', '‘'],
  ['rsquo', '’'],
  ['ldquo', '“'],
  ['rdquo', '”'],
  ['bull', '•'],
  ['hellip', '…'],
  ['euro', '€'],
]);

const BLOCK =
  /^(?:address|article|blockquote|center|dd|div|dl|dt|footer|h[1-6]|header|hr|li|ol|p|pre|section|table|tr|ul)$/;
const HIDDEN = /^(?:script|style|title)$/;

/**
 * Bỏ thẻ HTML, giữ chữ, xuống dòng theo khối và ô bảng. Quét một lượt bằng `indexOf`, thư viết
 * sai hay bị cắt giữa thẻ vẫn chạy tuyến tính. Kết quả có thể chứa `<` (từ `&lt;`): là chữ
 * thô, không phải HTML đã làm sạch.
 */
export function htmlToText(html: string): string {
  const out: string[] = [];
  let lineStart = true;
  const add = (text: string) => {
    if (!text) return;
    out.push(text);
    lineStart = text.endsWith('\n');
  };
  const addText = (text: string) => {
    const collapsed = text.replace(/[ \t\r\n\f]+/g, ' ');
    add(decodeEntities(lineStart ? collapsed.trimStart() : collapsed));
  };

  let at = 0;
  while (at < html.length) {
    const open = html.indexOf('<', at);
    if (open < 0) {
      addText(html.slice(at));
      break;
    }
    addText(html.slice(at, open));
    if (html.startsWith('<!--', open)) {
      // + 2: `<!-->` và `<!--->` đóng ngay, như trình duyệt.
      const end = html.indexOf('-->', open + 2);
      at = end < 0 ? html.length : end + 3;
      continue;
    }
    if (!/[a-z/!?]/i.test(html.charAt(open + 1))) {
      add('<');
      at = open + 1;
      continue;
    }
    const close = html.indexOf('>', open);
    if (close < 0) break;
    at = close + 1;
    const tag = /^<(\/?)([a-z][a-z0-9]{0,15})(?![a-z0-9])/i.exec(
      html.slice(open, Math.min(close, open + 20)),
    );
    if (!tag) continue;
    const name = tag[2].toLowerCase();
    if (!tag[1] && HIDDEN.test(name)) {
      const end = new RegExp(`</${name}`, 'gi');
      end.lastIndex = at;
      at = end.exec(html)?.index ?? html.length;
    } else if (name === 'br' || (BLOCK.test(name) && !lineStart)) {
      add('\n');
    } else if (tag[1] && (name === 'td' || name === 'th') && !lineStart) {
      add('\t');
    }
  }

  return out
    .join('')
    .split('\n')
    .map((line) =>
      line
        .replace(/[ \t\u00a0]+/g, (gap) => (gap.includes('\t') ? '\t' : ' '))
        .trim(),
    )
    .join('\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

function decodeEntities(text: string): string {
  return text.replace(
    /&(?:#(\d{1,7})|#x([\da-f]{1,6})|([a-z][a-z\d]{1,7}));/gi,
    (whole, decimal?: string, hex?: string, name?: string) => {
      if (name) return ENTITIES.get(name) ?? whole;
      const code = decimal ? parseInt(decimal, 10) : parseInt(hex ?? '', 16);
      const valid = code <= 0x10ffff && (code < 0xd800 || code > 0xdfff);
      return valid ? String.fromCodePoint(code) : whole;
    },
  );
}
