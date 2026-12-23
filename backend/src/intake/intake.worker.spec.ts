import { Logger } from '@nestjs/common';
import type { IntakeService } from './intake.service.js';
import { IntakeWorker } from './intake.worker.js';
import { MailboxMessageError, type MailboxReader } from './mailbox-reader.js';

const reader: MailboxReader = { read: vi.fn() };
const account = { user: 'he.thong@gmail.com', password: 'bi-mat' };

afterEach(() => {
  vi.restoreAllMocks();
});

describe('IntakeWorker', () => {
  it('chưa cấu hình hộp thư thì không đọc', async () => {
    const poll = vi.fn();
    const worker = new IntakeWorker(
      { poll } as unknown as IntakeService,
      null,
      null,
    );
    worker.onApplicationBootstrap();
    await worker.onModuleDestroy();
    expect(poll).not.toHaveBeenCalled();
  });

  it('lỗi đọc thư không làm sập máy chủ, log không chứa lời lỗi; tắt máy thì dừng ngay', async () => {
    const error = vi
      .spyOn(Logger.prototype, 'error')
      .mockImplementation(() => {});
    const poll = vi
      .fn()
      .mockRejectedValue(
        Object.assign(new Error('khach@example.com bi-mat'), { code: 'EFAIL' }),
      );
    const worker = new IntakeWorker(
      { poll } as unknown as IntakeService,
      account,
      reader,
    );
    worker.onApplicationBootstrap();
    await vi.waitFor(() => expect(error).toHaveBeenCalled());
    await worker.onModuleDestroy();
    expect(poll).toHaveBeenCalledTimes(1);
    expect(error.mock.calls).toEqual([
      ['Khong doc duoc hop thu kenh: Error EFAIL'],
    ]);
  });

  it('lỗi ở một thư thì log có UID, không có lời lỗi', async () => {
    const error = vi
      .spyOn(Logger.prototype, 'error')
      .mockImplementation(() => {});
    const poll = vi
      .fn()
      .mockRejectedValue(new MailboxMessageError('khach@example.com', 42));
    const worker = new IntakeWorker(
      { poll } as unknown as IntakeService,
      account,
      reader,
    );
    worker.onApplicationBootstrap();
    await vi.waitFor(() => expect(error).toHaveBeenCalled());
    await worker.onModuleDestroy();
    expect(error.mock.calls).toEqual([
      ['Khong doc duoc hop thu kenh: MailboxMessageError UID 42'],
    ]);
  });
});
