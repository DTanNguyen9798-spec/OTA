import type { DatabaseService } from '../database/database.service.js';
import { MailboxStatusService } from './mailbox-status.service.js';

const service = (
  query: ReturnType<typeof vi.fn>,
  user?: string,
  misconfigured = false,
) =>
  new MailboxStatusService(
    { query } as unknown as DatabaseService,
    user ? { user, password: 'bi-mat' } : null,
    misconfigured,
  );

describe('MailboxStatusService', () => {
  it('chưa cấu hình hộp thư thì không báo kẹt, không hỏi database', async () => {
    const query = vi.fn();
    expect(await service(query).status()).toEqual({
      stuck: false,
      lastReadAt: null,
      misconfigured: false,
    });
    expect(query).not.toHaveBeenCalled();
  });

  it('cấu hình điền dở hoặc sai thì chỉ báo cờ, không hỏi database', async () => {
    const query = vi.fn();
    expect(await service(query, undefined, true).status()).toEqual({
      stuck: false,
      lastReadAt: null,
      misconfigured: true,
    });
    expect(query).not.toHaveBeenCalled();
  });

  it('chưa thử đọc lượt nào thì không báo kẹt', async () => {
    const query = vi.fn().mockResolvedValue([]);
    expect(await service(query, 'he.thong@gmail.com').status()).toEqual({
      stuck: false,
      lastReadAt: null,
      misconfigured: false,
    });
  });
});
