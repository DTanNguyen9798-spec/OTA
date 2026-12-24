import { Logger } from '@nestjs/common';
import { ImapFlow } from 'imapflow';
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
  ImapFlow: vi.fn(),
}));

let reader: ImapMailboxReader;
const signal = () => new AbortController().signal;
const internalDate = new Date('2026-12-23T01:00:00Z');
const message = (uid: number) => ({
  uid,
  internalDate,
  headers: Buffer.from('To: a'),
  source: Buffer.from('thu goc'),
});
const never = () => new Promise<never>(() => {});
/** Trả lần lượt từng thư; `hang` thì sau đó treo mãi, kể cả khi đã đóng kết nối. */
async function* stream(items: object[], hang = false) {
  yield* items;
  if (hang) await never();
}

beforeEach(() => {
  vi.resetAllMocks();
  vi.mocked(ImapFlow).mockImplementation(function (options: unknown) {
    client.options = options;
    return client as unknown as ImapFlow;
  });
  reader = new ImapMailboxReader({
    user: 'he.thong@gmail.com',
    password: 'bi-mat',
  });
  client.connect.mockResolvedValue(undefined);
  client.mailboxOpen.mockResolvedValue({ uidValidity: 7n });
  client.fetch.mockImplementation((uids: number[]) =>
    stream(uids.map(message)),
  );
});

describe('ImapMailboxReader', () => {
  it('mở chế độ chỉ đọc, lấy header cần dùng và thư gốc có giới hạn, không log', async () => {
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
        source: { maxLength: 262_144 },
      },
      { uid: true },
    );
    expect(batch.messages[0].raw).toEqual(Buffer.from('thu goc'));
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
    client.fetch.mockImplementation(() => stream([{ uid: 1, internalDate }]));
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
    client.fetch.mockReturnValue(stream([message(12)]));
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
    client.fetch.mockImplementation(() => stream([]));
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

  it.each(['mailboxOpen', 'search'] as const)(
    '%s không bao giờ xong thì hết hạn vẫn báo lỗi',
    async (command) => {
      const stop = new AbortController();
      client.search.mockResolvedValue([]);
      client[command].mockReturnValue(never());
      const reading = reader.read(
        { uidValidity: 7, lastUid: 0 },
        5,
        stop.signal,
      );
      await vi.waitFor(() => expect(client[command]).toHaveBeenCalled());
      stop.abort();
      await expect(reading).rejects.toBe(stop.signal.reason);
    },
  );
});

describe('thư FETCH không trả về', () => {
  let mailbox: number[];
  let hanging: Set<number>;
  let lastUid: number;
  let warn: ReturnType<typeof vi.spyOn>;

  /** Đọc một lượt như IntakeService: thành công thì dời mốc. */
  const poll = async (stop = signal()) => {
    const reading = reader.read({ uidValidity: 7, lastUid }, 100, stop);
    reading.catch(() => {});
    await vi.advanceTimersByTimeAsync(15_000);
    const batch = await reading;
    lastUid = batch.lastUid;
    return {
      lastUid,
      uids: batch.messages.map((m) => m.uid),
      unreadable: batch.unreadableUid,
    };
  };
  const asked = () => client.fetch.mock.calls.map(([uids]) => uids as number[]);
  const stuckAt = (uid: number) => ({ name: 'MailboxMessageError', uid });

  beforeEach(() => {
    vi.useFakeTimers();
    warn = vi.spyOn(Logger.prototype, 'warn').mockImplementation(() => {});
    mailbox = [11, 12, 13, 14];
    hanging = new Set();
    lastUid = 10;
    client.search.mockImplementation(() => Promise.resolve(mailbox));
    client.fetch.mockImplementation((uids: number[]) => {
      const at = uids.findIndex((uid) => hanging.has(uid));
      return at < 0
        ? stream(uids.map(message))
        : stream(uids.slice(0, at).map(message), true);
    });
  });
  afterEach(() => {
    vi.useRealTimers();
    warn.mockRestore();
  });

  it('giữ các thư trước nó, đọc riêng 3 lần rồi mới bỏ qua có báo, sau đó đọc tiếp', async () => {
    hanging.add(13);
    expect(await poll()).toEqual({ lastUid: 12, uids: [11, 12] });
    await expect(poll()).rejects.toMatchObject(stuckAt(13));
    await expect(poll()).rejects.toMatchObject(stuckAt(13));
    expect(await poll()).toEqual({ lastUid: 13, uids: [], unreadable: 13 });
    expect(await poll()).toEqual({ lastUid: 14, uids: [14] });
    expect(asked()).toEqual([[11, 12, 13, 14], [13], [13], [13], [14]]);
    expect(client.close).toHaveBeenCalledTimes(5);
    expect(warn.mock.calls).toEqual([
      ['IMAP FETCH dung o UID 13, luot sau doc rieng'],
      ['Bo qua UID 13 sau 3 lan khong doc duoc, dua vao can xem tay'],
    ]);
  });

  it('cả lô treo ngay từ đầu thì lần đó chưa tính, vì chưa chắc do thư đầu', async () => {
    hanging.add(11);
    for (let i = 0; i < 3; i++) {
      await expect(poll()).rejects.toMatchObject(stuckAt(11));
    }
    expect(await poll()).toMatchObject({ lastUid: 11, unreadable: 11 });
    expect(asked()).toEqual([[11, 12, 13, 14], [11], [11], [11]]);
  });

  it('đọc riêng mà được thì ghi bình thường, không bỏ qua', async () => {
    hanging.add(11);
    await expect(poll()).rejects.toMatchObject(stuckAt(11));
    hanging.clear();
    expect(await poll()).toEqual({ lastUid: 11, uids: [11] });
    expect(await poll()).toEqual({ lastUid: 14, uids: [12, 13, 14] });
  });

  it('thư kẹt bị xoá thì đọc các thư sau như thường', async () => {
    hanging.add(11);
    await expect(poll()).rejects.toMatchObject(stuckAt(11));
    mailbox = [12, 13];
    expect(await poll()).toEqual({ lastUid: 13, uids: [12, 13] });
  });

  it('thư về không theo thứ tự: chỉ dời mốc tới trước thư còn thiếu', async () => {
    client.fetch.mockReturnValueOnce(
      stream([message(14), message(12), message(11)], true),
    );
    expect(await poll()).toEqual({ lastUid: 12, uids: [11, 12] });
  });

  it('FETCH xong mà mãi thiếu một thư còn trong hộp thì xử lý như bị treo', async () => {
    client.fetch.mockImplementation((uids: number[]) =>
      stream(uids.filter((uid) => uid !== 12).map(message)),
    );
    expect(await poll()).toEqual({ lastUid: 11, uids: [11] });
    await expect(poll()).rejects.toMatchObject(stuckAt(12));
    await expect(poll()).rejects.toMatchObject(stuckAt(12));
    expect(await poll()).toMatchObject({ lastUid: 12, unreadable: 12 });
  });

  it('mất kết nối hoặc hết hạn chung không tính cho thư nào', async () => {
    mailbox = [11];
    client.connect.mockRejectedValue(new Error('mat mang'));
    for (let i = 0; i < 4; i++)
      await expect(poll()).rejects.toThrow('mat mang');
    client.connect.mockResolvedValue(undefined);
    client.fetch.mockImplementation(() => ({
      next: () => Promise.reject(new Error('dut ket noi')),
    }));
    for (let i = 0; i < 4; i++) {
      await expect(poll()).rejects.toThrow('dut ket noi');
    }
    client.fetch.mockImplementation(() => stream([], true));
    for (let i = 0; i < 4; i++) {
      const stop = new AbortController();
      setTimeout(() => stop.abort(), 14_000);
      await expect(poll(stop.signal)).rejects.toMatchObject({
        name: 'AbortError',
      });
    }
    // Lần treo thật đầu tiên mới là lần một.
    await expect(poll()).rejects.toMatchObject(stuckAt(11));
  });

  /** Thư trong `hanging` làm đứt kết nối: FETCH ném lỗi, hoặc dừng sớm rồi SEARCH hỏi lại lỗi. */
  const dropConnection = (how: 'throw' | 'end') => {
    let dropped = false;
    client.connect.mockImplementation(() => {
      dropped = false;
      return Promise.resolve();
    });
    client.search.mockImplementation(() =>
      dropped
        ? Promise.reject(new Error('dut ket noi'))
        : Promise.resolve(mailbox),
    );
    client.fetch.mockImplementation(async function* (uids: number[]) {
      for (const uid of uids) {
        if (hanging.has(uid)) {
          dropped = true;
          if (how === 'throw') throw new Error('dut ket noi');
          return;
        }
        yield await Promise.resolve(message(uid));
      }
    });
  };

  it.each(['throw', 'end'] as const)(
    'thư làm đứt kết nối (%s): giữ phần đã nhận, đọc riêng, không tự bỏ qua',
    async (how) => {
      dropConnection(how);
      hanging.add(13);
      expect(await poll()).toEqual({ lastUid: 12, uids: [11, 12] });
      for (let i = 0; i < 5; i++) {
        await expect(poll()).rejects.toThrow('dut ket noi');
      }
      expect(lastUid).toBe(12);
      expect(warn.mock.calls).toEqual([
        ['IMAP loi o UID 13, luot sau doc rieng'],
        ...Array<string[]>(5).fill(['IMAP loi khi dang doc UID 13']),
      ]);
      hanging.clear();
      expect(await poll()).toEqual({ lastUid: 13, uids: [13] });
      expect(await poll()).toEqual({ lastUid: 14, uids: [14] });
      expect(asked()).toEqual([
        [11, 12, 13, 14],
        ...Array<number[]>(6).fill([13]),
        [14],
      ]);
    },
  );

  it('đứt kết nối giữa các lần treo thì không cộng thêm, cũng không xoá số lần đã đếm', async () => {
    hanging.add(11);
    for (let i = 0; i < 3; i++) {
      await expect(poll()).rejects.toMatchObject(stuckAt(11));
    }
    client.fetch.mockImplementationOnce(() => ({
      next: () => Promise.reject(new Error('dut ket noi')),
    }));
    await expect(poll()).rejects.toThrow('dut ket noi');
    expect(await poll()).toMatchObject({ lastUid: 11, unreadable: 11 });
  });

  it('đứt kết nối khi chỉ nhận được thư phía sau thì báo lỗi, không dời mốc', async () => {
    client.fetch.mockImplementationOnce(async function* () {
      yield await Promise.resolve(message(12));
      throw new Error('dut ket noi');
    });
    await expect(poll()).rejects.toThrow('dut ket noi');
    expect(await poll()).toEqual({ lastUid: 14, uids: [11, 12, 13, 14] });
  });

  it.each([
    { received: [11], result: { lastUid: 11, uids: [11] } },
    { received: [], result: null },
  ])(
    'tắt máy chủ lúc đang hỏi lại thư thiếu, đã nhận $received: không nghi thư nào',
    async ({ received, result }) => {
      const stop = new AbortController();
      client.fetch.mockReturnValueOnce(stream(received.map(message)));
      client.search
        .mockResolvedValueOnce(mailbox)
        .mockImplementationOnce(() => {
          stop.abort();
          return never();
        });
      const reading = poll(stop.signal);
      if (result) expect(await reading).toEqual(result);
      else await expect(reading).rejects.toMatchObject({ name: 'AbortError' });
      expect(warn).not.toHaveBeenCalled();
      // Lượt sau đọc cả lô, không đọc riêng.
      expect(await poll()).toMatchObject({ lastUid: 14 });
    },
  );

  it('hết hạn khi thư vẫn đang về thì giữ phần đã nhận', async () => {
    client.fetch.mockReturnValueOnce(stream([message(11)], true));
    const stop = new AbortController();
    setTimeout(() => stop.abort(), 14_000);
    expect(await poll(stop.signal)).toEqual({ lastUid: 11, uids: [11] });
  });

  it('ghi database hỏng lúc bỏ qua thì lượt sau báo bỏ qua lại ngay', async () => {
    mailbox = [11];
    hanging.add(11);
    await expect(poll()).rejects.toMatchObject(stuckAt(11));
    await expect(poll()).rejects.toMatchObject(stuckAt(11));
    expect(await poll()).toMatchObject({ unreadable: 11 });
    lastUid = 10;
    expect(await poll()).toMatchObject({ unreadable: 11 });
  });
});
