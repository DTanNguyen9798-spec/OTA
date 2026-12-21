import { Logger } from '@nestjs/common';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { DatabaseService } from '../database/database.service.js';
import {
  OutboxWorker,
  type OutboxEvent,
  type OutboxHandler,
} from './outbox.worker.js';

const HOTEL = '00000000-0000-4000-8000-0000000000a1';
// Dữ liệu riêng tư: không được lọt vào log.
const PHONE = '0901234567';
const NICKNAME = 'Be Na';

function claimed(
  id: string,
  attempts = 1,
  over: Partial<OutboxEvent> = {},
): OutboxEvent & { attempts: number } {
  return {
    id,
    type: 'booking.confirmed',
    hotelId: HOTEL,
    bookingId: `booking-${id}`,
    createdAt: new Date('2026-12-21T03:00:00Z'),
    attempts,
    ...over,
  };
}

function setup(events: object[]) {
  // eslint-disable-next-line @typescript-eslint/no-unused-vars
  const query = vi.fn(async (sql: string, _params?: unknown[]): Promise<object[]> => {
    if (sql.includes('WITH next AS MATERIALIZED')) return events;
    return [];
  });
  const worker = new OutboxWorker({ query } as unknown as DatabaseService);
  const calls = (part: string) =>
    query.mock.calls.filter(([sql]) => sql.includes(part));
  return { worker, query, calls };
}

let logs: string[];

beforeEach(() => {
  logs = [];
  for (const level of ['log', 'warn', 'error'] as const) {
    vi.spyOn(Logger.prototype, level).mockImplementation((message: unknown) => {
      logs.push(String(message));
    });
  }
});

afterEach(() => {
  vi.restoreAllMocks();
});

function expectPrivateLogs() {
  for (const line of logs) {
    expect(line).not.toContain(PHONE);
    expect(line).not.toContain(NICKNAME);
  }
}

describe('OutboxWorker.deliverBatch: nhan viec', () => {
  it('khong co su kien: tra 0, khong goi handler, khong ghi gi them', async () => {
    const { worker, query } = setup([]);
    const handler = vi.fn<OutboxHandler>(async () => {});
    expect(await worker.deliverBatch(handler)).toBe(0);
    expect(handler).not.toHaveBeenCalled();
    expect(query).toHaveBeenCalledTimes(1);
  });

  it('nhan bang SKIP LOCKED, moi booking chi lay su kien cu nhat, doi available_at thay vi giu transaction', async () => {
    const { worker, calls } = setup([]);
    await worker.deliverBatch(vi.fn<OutboxHandler>(async () => {}));
    const [[sql, params]] = calls('WITH next AS MATERIALIZED');
    expect(sql).toContain('FOR UPDATE SKIP LOCKED');
    expect(sql).toMatch(/earlier\.booking_id = e\.booking_id AND earlier\.id < e\.id/);
    expect(sql).toContain('attempts = attempts + 1');
    expect(sql).toContain('available_at <= now()');
    // Lô 50, hạn giữ 30 giây (dài hơn hạn chờ handler 5 giây).
    expect(params).toEqual([50, 30]);
  });
});

describe('OutboxWorker.deliverBatch: gui thanh cong', () => {
  it('goi handler voi su kien khong kem attempts, roi xoa dung lan nhan', async () => {
    const { worker, calls } = setup([claimed('11', 2)]);
    const handler = vi.fn<OutboxHandler>(async () => {});
    expect(await worker.deliverBatch(handler)).toBe(1);
    expect(handler).toHaveBeenCalledTimes(1);
    const [event, signal] = handler.mock.calls[0];
    expect(event).toEqual({
      id: '11',
      type: 'booking.confirmed',
      hotelId: HOTEL,
      bookingId: 'booking-11',
      createdAt: new Date('2026-12-21T03:00:00Z'),
    });
    expect(event).not.toHaveProperty('attempts');
    expect(signal).toBeInstanceOf(AbortSignal);
    expect(signal.aborted).toBe(false);
    const [[sql, params]] = calls('DELETE FROM outbox_events');
    expect(sql).toContain('WHERE id = $1 AND attempts = $2');
    expect(params).toEqual(['11', 2]);
    expect(calls('SET available_at')).toHaveLength(0);
  });

  it('gui ca lo: moi su kien mot lan', async () => {
    const { worker, calls } = setup([claimed('1'), claimed('2'), claimed('3')]);
    const handler = vi.fn<OutboxHandler>(async () => {});
    expect(await worker.deliverBatch(handler)).toBe(3);
    expect(handler.mock.calls.map(([e]) => e.id).sort()).toEqual(['1', '2', '3']);
    expect(calls('DELETE FROM outbox_events')).toHaveLength(3);
  });
});

describe('OutboxWorker.deliverBatch: gui loi', () => {
  it.each([
    [1, 2],
    [2, 4],
    [3, 5],
    [10, 5],
    [50, 5],
  ])('lan %i loi: khong xoa, thu lai sau %i giay', async (attempts, delay) => {
    const { worker, calls } = setup([claimed('21', attempts)]);
    const handler = vi.fn<OutboxHandler>(async () => {
      throw new Error('fcm down');
    });
    expect(await worker.deliverBatch(handler)).toBe(1);
    expect(calls('DELETE FROM outbox_events')).toHaveLength(0);
    const [[sql, params]] = calls('SET available_at');
    expect(sql).toContain('WHERE id = $1 AND attempts = $2');
    expect(params).toEqual(['21', attempts, delay]);
  });

  it('khong bo cuoc: lan thu thu 1000 van hen gui lai', async () => {
    const { worker, calls } = setup([claimed('22', 1000)]);
    await worker.deliverBatch(async () => {
      throw new Error('x');
    });
    expect(calls('SET available_at')).toHaveLength(1);
    expect(calls('DELETE FROM outbox_events')).toHaveLength(0);
  });

  it('handler nem loi dong bo: van tinh la gui loi, khong sap', async () => {
    const { worker, calls } = setup([claimed('23')]);
    const handler: OutboxHandler = () => {
      throw new Error('sync');
    };
    await expect(worker.deliverBatch(handler)).resolves.toBe(1);
    expect(calls('SET available_at')).toHaveLength(1);
  });

  it('log chi co loai, ID, so lan va ten loi; khong co message cua dich vu ngoai', async () => {
    const { worker } = setup([claimed('24')]);
    await worker.deliverBatch(async () => {
      const error = new Error(`gui toi ${PHONE} cho ${NICKNAME} loi`);
      (error as Error & { code: string }).code = 'E_FCM';
      throw error;
    });
    expect(logs).toHaveLength(1);
    expect(logs[0]).toContain('booking.confirmed');
    expect(logs[0]).toContain('#24');
    expect(logs[0]).toContain('Error E_FCM');
    expectPrivateLogs();
  });

  it('mot su kien loi khong chan su kien khac trong lo', async () => {
    const { worker, calls } = setup([claimed('31'), claimed('32')]);
    await worker.deliverBatch(async (event) => {
      if (event.id === '31') throw new Error('x');
    });
    expect(calls('SET available_at')[0][1]).toEqual(['31', 1, 2]);
    expect(calls('DELETE FROM outbox_events')[0][1]).toEqual(['32', 1]);
  });

  it('loi database khi xoa: nem loi sau khi da xu ly ca lo', async () => {
    const { worker, query } = setup([claimed('41'), claimed('42')]);
    const real = query.getMockImplementation()!;
    query.mockImplementation(async (sql: string) => {
      if (sql.includes('DELETE')) throw new Error('db down');
      return real(sql);
    });
    const handler = vi.fn<OutboxHandler>(async () => {});
    await expect(worker.deliverBatch(handler)).rejects.toThrow('db down');
    expect(handler).toHaveBeenCalledTimes(2);
  });
});

describe('OutboxWorker.start / onModuleDestroy', () => {
  it('goi start hai lan thi bao loi; tat may chu thi cac vong dung', async () => {
    const { worker } = setup([]);
    const handler = vi.fn<OutboxHandler>(async () => {});
    worker.start(handler);
    expect(() => worker.start(handler)).toThrow('OutboxWorker da chay');
    await worker.onModuleDestroy();
  });

  it('khong doc duoc outbox: log ten loi, khong lo message, vong van dung khi tat', async () => {
    const { worker, query } = setup([]);
    query.mockImplementation(async () => {
      throw new Error(`loi ${PHONE}`);
    });
    worker.start(vi.fn<OutboxHandler>(async () => {}));
    await worker.onModuleDestroy();
    // Bốn vòng chạy song song, mỗi vòng thử đọc một lần.
    expect(query).toHaveBeenCalledTimes(4);
    expect(logs.every((l) => l.startsWith('Khong doc duoc outbox'))).toBe(true);
    expectPrivateLogs();
  });
});
