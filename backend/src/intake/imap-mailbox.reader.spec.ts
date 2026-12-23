import { Logger } from '@nestjs/common';
import { ImapMailboxReader } from './imap-mailbox.reader.js';

const client = vi.hoisted(() => ({
  options: undefined as unknown,
  on: vi.fn(),
  connect: vi.fn(),
  mailboxOpen: vi.fn(),
  search: vi.fn(),
  fetch: vi.fn(),
  close: vi.fn(),
}));

vi.mock('imapflow', () => ({
  ImapFlow: vi.fn(function (options: unknown) {
    client.options = options;
    return client;
  }),
}));

const reader = new ImapMailboxReader({
  user: 'he.thong@gmail.com',
  password: 'bi-mat',
});
const signal = () => new AbortController().signal;
const internalDate = new Date('2026-12-23T01:00:00Z');

beforeEach(() => {
  vi.clearAllMocks();
  client.connect.mockResolvedValue(undefined);
  client.mailboxOpen.mockResolvedValue({ uidValidity: 7n });
  client.fetch.mockImplementation((uids: number[]) =>
    uids.map((uid) => ({ uid, internalDate, headers: Buffer.from('To: a') })),
  );
});

describe('ImapMailboxReader', () => {
  it('mở chế độ chỉ đọc, chỉ lấy header cần dùng, không log', async () => {
    client.search.mockResolvedValue([12, 11]);
    const batch = await reader.read(
      { uidValidity: 7, lastUid: 10 },
      5,
      signal(),
    );
    expect(client.options).toMatchObject({ secure: true, logger: false });
    expect(client.mailboxOpen).toHaveBeenCalledWith('INBOX', {
      readOnly: true,
    });
    expect(client.search).toHaveBeenCalledWith({ uid: '11:*' }, { uid: true });
    expect(client.fetch).toHaveBeenCalledWith(
      [11, 12],
      {
        uid: true,
        internalDate: true,
        headers: ['message-id', 'from', 'delivered-to', 'to'],
      },
      { uid: true },
    );
    expect(batch).toMatchObject({ uidValidity: 7, lastUid: 12 });
    expect(batch.messages.map((m) => m.uid)).toEqual([11, 12]);
    expect(client.close).toHaveBeenCalled();
  });

  it('không có thư mới: bỏ thư cuối mà IMAP luôn trả kèm, giữ mốc cũ', async () => {
    client.search.mockResolvedValue([10]);
    expect(
      await reader.read({ uidValidity: 7, lastUid: 10 }, 5, signal()),
    ).toEqual({ uidValidity: 7, lastUid: 10, messages: [] });
    expect(client.fetch).not.toHaveBeenCalled();
  });

  it('UIDVALIDITY đổi thì đọc lại từ đầu, mỗi lượt không quá giới hạn', async () => {
    client.search.mockResolvedValue([3, 1, 2]);
    const batch = await reader.read(
      { uidValidity: 6, lastUid: 99 },
      2,
      signal(),
    );
    expect(client.search).toHaveBeenCalledWith({ uid: '1:*' }, { uid: true });
    expect(batch.lastUid).toBe(2);
  });

  it('lệnh lỗi hoặc thư thiếu header thì báo lỗi, không coi là đã đọc', async () => {
    const read = () => reader.read({ uidValidity: 7, lastUid: 0 }, 5, signal());
    client.search.mockResolvedValue(false);
    await expect(read()).rejects.toThrow();
    client.search.mockResolvedValue([1]);
    client.fetch.mockReturnValue([{ uid: 1, internalDate }]);
    await expect(read()).rejects.toMatchObject({
      name: 'MailboxMessageError',
      uid: 1,
    });
    expect(client.close).toHaveBeenCalledTimes(2);
  });

  it('FETCH trả thiếu thư thì ghi UID thiếu ra log, vẫn đi tiếp', async () => {
    const warn = vi
      .spyOn(Logger.prototype, 'warn')
      .mockImplementation(() => {});
    // SEARCH lần hai: thư 11 đã bị xoá.
    client.search.mockResolvedValueOnce([11, 12]).mockResolvedValueOnce([]);
    client.fetch.mockReturnValue([
      { uid: 12, internalDate, headers: Buffer.from('To: a') },
    ]);
    const batch = await reader.read(
      { uidValidity: 7, lastUid: 10 },
      5,
      signal(),
    );
    expect(batch.lastUid).toBe(12);
    expect(warn).toHaveBeenCalledWith('IMAP FETCH khong tra ve UID: 11');
    warn.mockRestore();
  });

  it('FETCH trả thiếu mà thư vẫn còn trên máy chủ thì báo lỗi, không dời mốc', async () => {
    client.fetch.mockReturnValue([]);
    const read = () =>
      reader.read({ uidValidity: 7, lastUid: 10 }, 5, signal());
    client.search.mockResolvedValueOnce([11]).mockResolvedValueOnce([11]);
    await expect(read()).rejects.toMatchObject({
      name: 'MailboxMessageError',
      uid: 11,
    });
    expect(client.search).toHaveBeenLastCalledWith(
      { uid: '11' },
      { uid: true },
    );
    // Hỏi lại mà bị từ chối thì cũng không coi là đã xoá.
    client.search.mockResolvedValueOnce([11]).mockResolvedValueOnce(false);
    await expect(read()).rejects.toThrow('IMAP SEARCH loi');
  });

  it('quá hạn thì đóng kết nối', async () => {
    const stop = new AbortController();
    client.search.mockImplementation(() => {
      stop.abort();
      return Promise.resolve([]);
    });
    await expect(
      reader.read({ uidValidity: 7, lastUid: 0 }, 5, stop.signal),
    ).rejects.toThrow();
    expect(client.close).toHaveBeenCalled();
  });

  it('quá hạn khi đang kết nối mà connect() không bao giờ xong thì vẫn báo lỗi', async () => {
    const stop = new AbortController();
    client.connect.mockReturnValue(new Promise(() => {}));
    const reading = reader.read({ uidValidity: 7, lastUid: 0 }, 5, stop.signal);
    stop.abort();
    await expect(reading).rejects.toThrow();
    expect(client.close).toHaveBeenCalled();
    expect(client.options).toMatchObject({ connectionTimeout: 15_000 });
  });
});
