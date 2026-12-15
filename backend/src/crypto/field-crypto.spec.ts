import { randomBytes } from 'node:crypto';
import {
  FieldCrypto,
  FieldCryptoUnavailableError,
  FieldDecryptError,
  keyVersionOf,
} from './field-crypto.js';

const newKey = () => randomBytes(32).toString('base64');
const PHONE = '+84901234567';
const CONTEXT = 'alert_contacts.phone:hotel:contact';

describe('FieldCrypto', () => {
  const key1 = newKey();
  const key2 = newKey();

  it('ma hoa roi giai ma ra dung chuoi goc', () => {
    const crypto = new FieldCrypto(`1:${key1}`);
    expect(crypto.available).toBe(true);
    const sealed = crypto.encrypt(PHONE, CONTEXT);
    expect(sealed).toMatch(/^v1\.[A-Za-z0-9_-]+$/);
    expect(sealed).not.toContain('901234567');
    expect(crypto.decrypt(sealed, CONTEXT)).toBe(PHONE);
  });

  it('moi lan ma hoa ra ban ma khac nhau', () => {
    const crypto = new FieldCrypto(`1:${key1}`);
    expect(crypto.encrypt(PHONE, CONTEXT)).not.toBe(
      crypto.encrypt(PHONE, CONTEXT),
    );
  });

  it('sai ngu canh, ban ma bi sua hoac cat ngan thi khong giai ma', () => {
    const crypto = new FieldCrypto(`1:${key1}`);
    const sealed = crypto.encrypt(PHONE, CONTEXT);
    expect(() => crypto.decrypt(sealed, `${CONTEXT}x`)).toThrow(
      FieldDecryptError,
    );
    const body = Buffer.from(sealed.slice(3), 'base64url');
    body[body.length - 20] ^= 1;
    expect(() =>
      crypto.decrypt(`v1.${body.toString('base64url')}`, CONTEXT),
    ).toThrow(FieldDecryptError);
    expect(() => crypto.decrypt(sealed.slice(0, 20), CONTEXT)).toThrow(
      FieldDecryptError,
    );
    expect(() => crypto.decrypt('khong phai ban ma', CONTEXT)).toThrow(
      FieldDecryptError,
    );
  });

  it('doi khoa: khoa moi nhat ma hoa, khoa cu van giai ma', () => {
    const old = new FieldCrypto(`1:${key1}`).encrypt(PHONE, CONTEXT);
    const rotated = new FieldCrypto(`2:${key2},1:${key1}`);
    expect(rotated.decrypt(old, CONTEXT)).toBe(PHONE);
    expect(rotated.needsReencrypt(old)).toBe(true);
    const fresh = rotated.encrypt(PHONE, CONTEXT);
    expect(fresh.startsWith('v2.')).toBe(true);
    expect(rotated.needsReencrypt(fresh)).toBe(false);
    expect(rotated.activeKeyVersion).toBe(2);
    expect(keyVersionOf(old)).toBe(1);
    expect(keyVersionOf('khong-phai-ban-ma')).toBeNull();
    expect(new FieldCrypto(undefined).activeKeyVersion).toBeNull();
    // Bỏ khoá cũ thì bản mã cũ không đọc được nữa.
    expect(() => new FieldCrypto(`2:${key2}`).decrypt(old, CONTEXT)).toThrow(
      FieldDecryptError,
    );
  });

  it('khoa khac cung so phien ban thi khong giai ma', () => {
    const sealed = new FieldCrypto(`1:${key1}`).encrypt(PHONE, CONTEXT);
    expect(() => new FieldCrypto(`1:${key2}`).decrypt(sealed, CONTEXT)).toThrow(
      FieldDecryptError,
    );
  });

  it.each([
    [undefined, 'thieu'],
    ['', 'thieu'],
    [`${newKey()}`, 'phien ban'],
    [`0:${newKey()}`, 'tu 1'],
    [`1:${randomBytes(16).toString('base64')}`, '32 byte'],
    [`1:${Buffer.alloc(32).toString('base64')}`, 'so 0'],
    [`1:${newKey()},1:${newKey()}`, 'trung phien ban'],
  ])('cau hinh %s thi tat, khong nem loi', (config, problem) => {
    const crypto = new FieldCrypto(config);
    expect(crypto.available).toBe(false);
    expect(crypto.problem).toContain(problem);
    expect(() => crypto.encrypt(PHONE, CONTEXT)).toThrow(
      FieldCryptoUnavailableError,
    );
  });

  it('thong bao loi cau hinh khong chua khoa', () => {
    const key = randomBytes(31).toString('base64');
    const crypto = new FieldCrypto(`1:${key}`);
    expect(crypto.problem).not.toContain(key);
  });

  it('hai phien ban cung mot khoa thi tat', () => {
    expect(new FieldCrypto(`1:${key1},2:${key1}`).problem).toContain(
      'trung khoa',
    );
  });
});
