import { createHash, randomBytes } from 'node:crypto';
import { type ExecutionContext, UnauthorizedException } from '@nestjs/common';
import { ROUTE_ARGS_METADATA } from '@nestjs/common/constants.js';
import { DeviceHash, OptionalDeviceHash } from './device-key.js';

type Factory = (data: unknown, context: ExecutionContext) => Buffer;

// Lấy hàm xử lý mà createParamDecorator gắn vào metadata của route.
function factoryOf(decorator: () => ParameterDecorator): Factory {
  class Probe {
    handle(@decorator() _device: Buffer) {}
  }
  const args = Reflect.getMetadata(ROUTE_ARGS_METADATA, Probe, 'handle') as
    Record<string, { factory: Factory }> | undefined;
  const entry = Object.values(args ?? {})[0];
  if (!entry) throw new Error('Khong tim thay factory cua decorator');
  return entry.factory;
}

function contextWith(headers: Record<string, unknown>): ExecutionContext {
  return {
    switchToHttp: () => ({ getRequest: () => ({ headers }) }),
  } as unknown as ExecutionContext;
}

const factory = factoryOf(DeviceHash);
const hashOf = (key: unknown) =>
  factory(undefined, contextWith({ 'x-device-key': key }));

// Khoá giả, không phải khoá thật của máy nào.
const FAKE_KEY = 'A'.repeat(21) + 'b'.repeat(20) + '-_';

describe('DeviceHash', () => {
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
    const error = (() => {
      try {
        hashOf(bad);
      } catch (e) {
        return e;
      }
      throw new Error('hashOf khong nem loi');
    })();
    expect(error).toBeInstanceOf(UnauthorizedException);
    const ex = error as UnauthorizedException;
    expect(ex.getStatus()).toBe(401);
    expect(ex.getResponse()).toEqual({
      statusCode: 401,
      message: 'Thiếu hoặc sai mã máy',
      errorCode: 'device_key_required',
    });
    expect(JSON.stringify(ex.getResponse())).not.toContain(bad);
  });
});

describe('OptionalDeviceHash', () => {
  const optional = factoryOf(OptionalDeviceHash);

  it('khoa dung thi bam giong DeviceHash', () => {
    const context = contextWith({ 'x-device-key': FAKE_KEY });
    expect(optional(undefined, context)).toEqual(hashOf(FAKE_KEY));
  });

  it.each([[undefined], [''], ['sai-dang'], [[FAKE_KEY]]])(
    'thieu hoac sai dang thi null, khong nem loi: %s',
    (key) => {
      expect(
        optional(undefined, contextWith({ 'x-device-key': key })),
      ).toBeNull();
    },
  );
});
