import { Controller, Get, Module, UseGuards } from '@nestjs/common';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { Test } from '@nestjs/testing';
import { Throttle, ThrottlerGuard, ThrottlerModule } from '@nestjs/throttler';
import { THROTTLER_OPTIONS } from './staff/throttler.options.js';
import request from 'supertest';
import {
  applyTrustProxy,
  readTrustProxy,
  TRUST_PROXY_ENV,
} from './trust-proxy.config.js';

const env = (value?: string): NodeJS.ProcessEnv =>
  value === undefined ? {} : { [TRUST_PROXY_ENV]: value };

describe('readTrustProxy', () => {
  it.each([undefined, '', '  ', 'off', 'OFF', 'false', '0'])(
    'tắt khi giá trị là %j',
    (value) => {
      expect(readTrustProxy(env(value))).toBeUndefined();
    },
  );

  it('nhận số proxy 1..5', () => {
    expect(readTrustProxy(env('1'))).toBe(1);
    expect(readTrustProxy(env(' 5 '))).toBe(5);
  });

  it('nhận danh sách IP, CIDR và tên dải của Express', () => {
    expect(
      readTrustProxy(env('loopback, 10.0.0.0/8,192.168.1.10,fd00:1::/48,::1')),
    ).toEqual(['loopback', '10.0.0.0/8', '192.168.1.10', 'fd00:1::/48', '::1']);
  });

  it.each([
    '10.0.0.0/8',
    '2001:db8::/32',
    'fd00:1234::/32',
    '::ffff:10.0.0.0/104',
    '::ffff:192.168.1.0/120',
    '::1/128',
  ])('nhận subnet đủ hẹp %j', (value) => {
    expect(readTrustProxy(env(value))).toEqual([value]);
  });

  it.each([
    'true',
    'TRUE',
    '*',
    'all',
    '6',
    '100',
    '-1',
    '1.5',
    '0.0.0.0/0',
    '::/0',
    '0.0.0.0/1',
    '0.0.0.0/1,128.0.0.0/1',
    '10.0.0.0/7',
    '::/1',
    '2001:db8::/31',
    '::ffff:0.0.0.0/96',
    '::ffff:0:0/96',
    '::ffff:10.0.0.0/103',
    '0:0:0:0:0:ffff:0.0.0.0/96',
    '::/96',
    '::/32',
    '0:0:1::/32',
    '10.0.0.0/33',
    'fd00::/129',
    '10.0.0.0/',
    '10.0.0.0/abc',
    '10.0.0',
    'loopback,',
    'loopback,,10.0.0.1',
    'example.com',
  ])('từ chối %j', (value) => {
    expect(() => readTrustProxy(env(value))).toThrow(TRUST_PROXY_ENV);
  });

  it('lỗi không in lại giá trị nhận được', () => {
    expect(() => readTrustProxy(env('bi-mat-dan-nham'))).toThrow(
      expect.objectContaining({
        message: expect.not.stringContaining('bi-mat-dan-nham'),
      }),
    );
  });
});

@Controller()
class IpController {
  @Get('ip')
  @UseGuards(ThrottlerGuard)
  ok() {
    return { ok: true };
  }
}

@Module({
  imports: [ThrottlerModule.forRoot([{ ttl: 60_000, limit: 1 }])],
  controllers: [IpController],
})
class IpTestModule {}

async function startApp(value?: string) {
  const moduleRef = await Test.createTestingModule({
    imports: [IpTestModule],
  }).compile();
  const app = moduleRef.createNestApplication<NestExpressApplication>();
  applyTrustProxy(app, env(value));
  await app.init();
  return app;
}

describe('applyTrustProxy với giới hạn tần suất', () => {
  it('mặc định tắt: X-Forwarded-For bị bỏ qua, hai khách chung hạn mức', async () => {
    const app = await startApp();
    try {
      const server = app.getHttpServer();
      await request(server)
        .get('/ip')
        .set('X-Forwarded-For', '203.0.113.1')
        .expect(200);
      await request(server)
        .get('/ip')
        .set('X-Forwarded-For', '203.0.113.2')
        .expect(429);
    } finally {
      await app.close();
    }
  });

  it('tin proxy loopback: mỗi khách một hạn mức theo X-Forwarded-For', async () => {
    const app = await startApp('loopback');
    try {
      const server = app.getHttpServer();
      await request(server)
        .get('/ip')
        .set('X-Forwarded-For', '203.0.113.1')
        .expect(200);
      await request(server)
        .get('/ip')
        .set('X-Forwarded-For', '203.0.113.2')
        .expect(200);
      await request(server)
        .get('/ip')
        .set('X-Forwarded-For', '203.0.113.1')
        .expect(429);
    } finally {
      await app.close();
    }
  });

  it('chỉ tin đúng proxy đã khai: khách tự chèn X-Forwarded-For giả không đổi được IP', async () => {
    // Proxy loopback nối thêm IP thật của khách vào cuối; phần khách tự gửi nằm trước.
    const app = await startApp('loopback');
    try {
      const server = app.getHttpServer();
      await request(server)
        .get('/ip')
        .set('X-Forwarded-For', '198.51.100.7, 203.0.113.9')
        .expect(200);
      await request(server)
        .get('/ip')
        .set('X-Forwarded-For', '198.51.100.8, 203.0.113.9')
        .expect(429);
    } finally {
      await app.close();
    }
  });
});

describe('giới hạn tần suất theo dải địa chỉ (cấu hình thật của máy chủ)', () => {
  @Module({
    imports: [
      ThrottlerModule.forRoot({
        ...THROTTLER_OPTIONS,
        throttlers: [{ ttl: 60_000, limit: 1 }],
      }),
    ],
    controllers: [IpController],
  })
  class NetworkTestModule {}

  it('route đặt @Throttle riêng vẫn đếm theo dải', async () => {
    @Controller()
    class OwnLimitController {
      @Get('own')
      @Throttle({ default: { ttl: 60_000, limit: 1 } })
      @UseGuards(ThrottlerGuard)
      ok() {
        return { ok: true };
      }
    }
    const moduleRef = await Test.createTestingModule({
      imports: [ThrottlerModule.forRoot(THROTTLER_OPTIONS)],
      controllers: [OwnLimitController],
    }).compile();
    const app = moduleRef.createNestApplication<NestExpressApplication>();
    applyTrustProxy(app, env('loopback'));
    await app.init();
    try {
      const server = app.getHttpServer();
      await request(server)
        .get('/own')
        .set('X-Forwarded-For', '2001:db8:1:2::1')
        .expect(200);
      await request(server)
        .get('/own')
        .set('X-Forwarded-For', '2001:db8:1:2::2')
        .expect(429);
    } finally {
      await app.close();
    }
  });

  it.each([
    ['IPv6 cùng /64 chung hạn mức', '2001:db8:1:2::1', '2001:db8:1:2::2', 429],
    ['IPv6 khác /64 tính riêng', '2001:db8:1:2::1', '2001:db8:1:3::1', 200],
    ['IPv4 tính từng địa chỉ', '203.0.113.1', '203.0.113.2', 200],
    [
      'IPv4 ánh xạ trong IPv6 như IPv4',
      '203.0.113.1',
      '::ffff:203.0.113.1',
      429,
    ],
  ])('%s', async (_, first, second, status) => {
    const moduleRef = await Test.createTestingModule({
      imports: [NetworkTestModule],
    }).compile();
    const app = moduleRef.createNestApplication<NestExpressApplication>();
    applyTrustProxy(app, env('loopback'));
    await app.init();
    try {
      const server = app.getHttpServer();
      await request(server)
        .get('/ip')
        .set('X-Forwarded-For', first)
        .expect(200);
      await request(server)
        .get('/ip')
        .set('X-Forwarded-For', second)
        .expect(status);
    } finally {
      await app.close();
    }
  });
});
