import { Agent, get } from 'node:http';
import type { AddressInfo } from 'node:net';
import { Test, TestingModule } from '@nestjs/testing';
import { Public } from '@nestjs/authentication';
import { Controller, Get, INestApplication } from '@nestjs/common';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from './../src/app.module.js';
import { HTTP_OPTIONS } from './../src/http-options.js';

@Public()
@Controller()
class SlowController {
  @Get('slow')
  async slow() {
    await new Promise((done) => setTimeout(done, 200));
    return { status: 'ok' };
  }
}

describe('AppController (e2e)', () => {
  let app: INestApplication<App>;

  beforeEach(async () => {
    const moduleFixture: TestingModule = await Test.createTestingModule({
      imports: [AppModule],
    }).compile();

    app = moduleFixture.createNestApplication();
    await app.init();
  });

  it('/health (GET)', () => {
    return request(app.getHttpServer())
      .get('/health')
      .expect(200)
      .expect({ status: 'ok' });
  });

  it('/ready (GET): có database thì 200', () =>
    request(app.getHttpServer())
      .get('/ready')
      .expect(200)
      .expect({ status: 'ok' }));

  afterEach(async () => {
    await app.close();
  });
});

// Proxy giữ kết nối và gọi liên tục: kết nối đang có yêu cầu dở lúc tắt không tự đóng, thiếu
// HTTP_OPTIONS thì `close` không bao giờ xong.
it('tắt được dù còn kết nối đang gọi liên tục, yêu cầu dở vẫn làm xong', async () => {
  const module = await Test.createTestingModule({
    imports: [AppModule],
    controllers: [SlowController],
  }).compile();
  const app = module.createNestApplication(HTTP_OPTIONS);
  await app.listen(0, '127.0.0.1');
  const { port } = app.getHttpServer().address() as AddressInfo;
  let calling = true;
  const answers: (number | undefined)[] = [];
  const agents = Array.from(
    { length: 4 },
    () => new Agent({ keepAlive: true, maxSockets: 1 }),
  );
  const call = (agent: Agent) =>
    new Promise<void>((done) => {
      get({ port, host: '127.0.0.1', path: '/slow', agent }, (res) => {
        answers.push(res.statusCode);
        res.resume().on('close', done);
      }).on('error', () => setTimeout(done, 50));
    });
  const callers = agents.map(async (agent) => {
    while (calling) await call(agent);
  });
  await vi.waitFor(() => expect(answers.length).toBeGreaterThanOrEqual(4));
  // Cả 4 kết nối đã gọi lần kế, máy chủ đang làm dở.
  await new Promise((done) => setTimeout(done, 50));
  const before = answers.length;
  const closing = app.close();
  const closed = await Promise.race([
    closing.then(() => true),
    new Promise((done) => setTimeout(done, 3_000, false)),
  ]);
  calling = false;
  await Promise.all(callers);
  agents.forEach((agent) => agent.destroy());
  await closing;
  expect(closed).toBe(true);
  // 4 yêu cầu dở đều xong; gọi thêm sau đó thì nhận 503.
  const after = answers.slice(before);
  expect(after.filter((code) => code === 200)).toHaveLength(4);
  expect(after.every((code) => code === 200 || code === 503)).toBe(true);
});
