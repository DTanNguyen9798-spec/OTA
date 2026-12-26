import { Logger, ServiceUnavailableException } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { AppController } from './app.controller.js';
import { DatabaseService } from './database/database.service.js';

describe('AppController', () => {
  const query = vi.fn();
  let controller: AppController;

  beforeEach(async () => {
    query.mockReset();
    const module = await Test.createTestingModule({
      controllers: [AppController],
      providers: [{ provide: DatabaseService, useValue: { query } }],
    }).compile();
    controller = module.get(AppController);
  });

  it('/health không gọi database', () => {
    expect(controller.health()).toEqual({ status: 'ok' });
    expect(query).not.toHaveBeenCalled();
  });

  it('/ready: database trả lời thì ok, hỏng thì 503', async () => {
    query.mockResolvedValueOnce([]);
    await expect(controller.ready()).resolves.toEqual({ status: 'ok' });

    const log = vi.spyOn(Logger.prototype, 'error').mockReturnValue(undefined);
    query.mockRejectedValueOnce(new Error('ECONNREFUSED 10.0.0.1'));
    await expect(controller.ready()).rejects.toBeInstanceOf(
      ServiceUnavailableException,
    );
    expect(log.mock.calls.flat().join()).not.toContain('10.0.0.1');
    log.mockRestore();
  });
});
