import { createHash, randomBytes } from 'node:crypto';
import { type ExecutionContext, UnauthorizedException } from '@nestjs/common';
import { ROUTE_ARGS_METADATA } from '@nestjs/common/constants.js';
import { DeviceHash } from './device-key.js';

type Factory = (data: unknown, context: ExecutionContext) => Buffer;

// Lấy hàm xử lý mà createParamDecorator gắn vào metadata của route.
function deviceHashFactory(): Factory {
  class Probe {
    handle(@DeviceHash() _device: Buffer) {}
  }
  const args = Reflect.getMetadata(ROUTE_ARGS_METADATA, Probe, 'handle') as
    Record<string, { factory: Factory }> | undefined;
  const entry = Object.values(args ?? {})[0];
  if (!entry) throw new Error('Khong tim thay factory cua DeviceHash');
  return entry.factory;
}

function contextWith(headers: Record<string, unknown>): ExecutionContext {
  return {
    switchToHttp: () => ({ getRequest: () => ({ headers }) }),
  } as unknown as ExecutionContext;
}

const factory = deviceHashFactory();
const hashOf = (key: unknown) =>
  factory(undefined, contextWith({ 'x-device-key': key }));

// Khoá giả, không phải khoá thật của máy nào.
const FAKE_KEY = 'A'.repeat(21) + 'b'.repeat(20) + '-_';

describe('DeviceHash', () => {
  it('khoa gia dung dinh dang 43 ky tu', () => {
    expect(FAKE_KEY).toHaveLength(43);
  });

  it('tra ve SHA-256 32 byte cua khoa', () => {
    const hash = hashOf(FAKE_KEY);
    expect(Buffer.isBuffer(hash)).toBe(true);
    expect(hash).toHaveLength(32);
    expect(hash.equals(createHash('sha256').update(FAKE_KEY).digest())).toBe(
      true,
    );
  });

  it('nhan khoa sinh tu 32 byte ngau nhien dang base64url', () => {
    const key = randomBytes(32).toString('base64url');
    expect(key).toHaveLength(43);
    expect(hashOf(key)).toHaveLength(32);
  });

  it('bam on dinh: cung khoa cho cung ket qua', () => {
    expect(hashOf(FAKE_KEY).equals(hashOf(FAKE_KEY))).toBe(true);
  });

  it('hai khoa khac nhau cho bam khac nhau', () => {
    const other = FAKE_KEY.slice(0, 42) + 'A';
    expect(hashOf(FAKE_KEY).equals(hashOf(other))).toBe(false);
  });

  it('khong tra ve khoa goc', () => {
    expect(hashOf(FAKE_KEY).toString('utf8')).not.toContain(FAKE_KEY);
  });

  it.each([
    ['thieu 1 ky tu', FAKE_KEY.slice(0, 42)],
    ['thua 1 ky tu', FAKE_KEY + 'A'],
    ['chuoi rong', ''],
    ['co dau = cua base64', FAKE_KEY.slice(0, 42) + '='],
    ['ky tu + cua base64 thuong', FAKE_KEY.slice(0, 42) + '+'],
    ['ky tu / cua base64 thuong', FAKE_KEY.slice(0, 42) + '/'],
    ['khoang trang', FAKE_KEY.slice(0, 42) + ' '],
    ['ky tu co dau', FAKE_KEY.slice(0, 42) + 'đ'],
    ['xuong dong cuoi', FAKE_KEY + '\n'],
    ['khoang trang dau', ' ' + FAKE_KEY.slice(1)],
  ])('tu choi khoa sai dinh dang: %s', (_, key) => {
    expect(() => hashOf(key)).toThrow(UnauthorizedException);
  });

  it.each([
    ['undefined', undefined],
    ['so', 123],
    ['mang', [FAKE_KEY]],
    ['null', null],
  ])('tu choi header khong phai chuoi: %s', (_, key) => {
    expect(() => hashOf(key)).toThrow(UnauthorizedException);
  });

  it('tu choi khi khong co header', () => {
    expect(() => factory(undefined, contextWith({}))).toThrow(
      UnauthorizedException,
    );
  });

  it('loi 401 co errorCode va khong nhac lai khoa', () => {
    const bad = FAKE_KEY.slice(0, 42);
    try {
      hashOf(bad);
      expect.unreachable();
    } catch (error) {
      expect(error).toBeInstanceOf(UnauthorizedException);
      const ex = error as UnauthorizedException;
      expect(ex.getStatus()).toBe(401);
      expect(ex.getResponse()).toEqual({
        statusCode: 401,
        message: 'Thiếu hoặc sai mã máy',
        errorCode: 'device_key_required',
      });
      expect(JSON.stringify(ex.getResponse())).not.toContain(bad);
    }
  });
});
