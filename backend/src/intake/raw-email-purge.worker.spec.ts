import { Logger } from '@nestjs/common';
import type { IntakeService } from './intake.service.js';
import { RawEmailPurgeWorker } from './raw-email-purge.worker.js';

const start = (purgeExpiredRaw: () => Promise<number>) => {
  const worker = new RawEmailPurgeWorker({
    purgeExpiredRaw,
  } as unknown as IntakeService);
  worker.onApplicationBootstrap();
  return worker;
};

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

describe('RawEmailPurgeWorker', () => {
  it('xoá lúc khởi động rồi mỗi giờ một lần, tắt máy thì dừng', async () => {
    vi.useFakeTimers();
    const purge = vi.fn().mockResolvedValue(0);
    const worker = start(purge);
    await vi.advanceTimersByTimeAsync(0);
    expect(purge).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(60 * 60_000);
    expect(purge).toHaveBeenCalledTimes(2);
    await worker.onModuleDestroy();
    await vi.advanceTimersByTimeAsync(60 * 60_000);
    expect(purge).toHaveBeenCalledTimes(2);
  });

  it('xoá lỗi thì log không chứa lời lỗi, giờ sau thử lại', async () => {
    vi.useFakeTimers();
    const error = vi
      .spyOn(Logger.prototype, 'error')
      .mockImplementation(() => {});
    const purge = vi
      .fn()
      .mockRejectedValueOnce(
        Object.assign(new Error('khach@example.com'), { code: '57P01' }),
      )
      .mockResolvedValue(0);
    const worker = start(purge);
    await vi.advanceTimersByTimeAsync(60 * 60_000);
    expect(purge).toHaveBeenCalledTimes(2);
    expect(error.mock.calls).toEqual([['Khong xoa duoc thu goc: Error 57P01']]);
    await worker.onModuleDestroy();
  });
});
