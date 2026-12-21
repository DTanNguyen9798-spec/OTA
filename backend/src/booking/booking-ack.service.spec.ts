import { ConflictException, NotFoundException } from '@nestjs/common';
import type pg from 'pg';
import { describe, expect, it, vi } from 'vitest';
import type { AuditService } from '../audit/audit.service.js';
import type { DatabaseService } from '../database/database.service.js';
import { BookingAckService } from './booking-ack.service.js';
import type { BookingActor } from './booking.service.js';

const HOTEL = '00000000-0000-4000-8000-0000000000a1';
const OTHER_HOTEL = '00000000-0000-4000-8000-0000000000a2';
const BOOKING = '00000000-0000-4000-8000-0000000000b1';
const STAFF = '00000000-0000-4000-8000-0000000000c1';
const FIRST_STAFF = '00000000-0000-4000-8000-0000000000c2';
const ACTOR: BookingActor = { hotelId: HOTEL, staffId: STAFF };
const ACK_AT = new Date('2026-12-18T04:00:30Z');

interface State {
  /** Dòng bookings trả về khi lọc theo id và khách sạn; null: không thấy. */
  status: string | null;
  /** Dòng chờ còn `waiting` thì UPDATE đổi được. */
  waiting: boolean;
  /** Đã có dòng booking_acks (kể cả đã nhận). */
  hasAck: boolean;
  acknowledgedBy: { staffId: string; displayName: string };
}

function service(over: Partial<State> = {}) {
  const state: State = {
    status: 'confirmed',
    waiting: true,
    hasAck: true,
    acknowledgedBy: { staffId: STAFF, displayName: 'Le tan 1' },
    ...over,
  };
  const query = vi.fn((sql: string, params: unknown[]) => {
    const result = (rows: object[]) =>
      Promise.resolve({ rows, rowCount: rows.length });
    if (sql.startsWith('SELECT status FROM bookings')) {
      // Giả lập WHERE hotel_id: đơn của khách sạn khác không ra dòng nào.
      if (state.status === null || params[1] !== HOTEL) return result([]);
      return result([{ status: state.status }]);
    }
    if (sql.includes('UPDATE booking_acks')) {
      if (!state.waiting) return result([]);
      state.waiting = false;
      state.acknowledgedBy = { staffId: params[1] as string, displayName: 'Le tan 1' };
      return result([{ waitedSeconds: 30 }]);
    }
    if (sql.includes('FROM booking_acks k')) {
      if (!state.hasAck) return result([]);
      return result([{ at: ACK_AT, ...state.acknowledgedBy }]);
    }
    throw new Error(`SQL la: ${sql}`);
  });
  const tx = { query } as unknown as pg.PoolClient;
  const transaction = vi.fn((work: (tx: pg.PoolClient) => Promise<unknown>) =>
    work(tx),
  );
  const record = vi.fn().mockResolvedValue(undefined);
  const svc = new BookingAckService(
    { transaction } as unknown as DatabaseService,
    { record } as unknown as AuditService,
  );
  const sqls = () => query.mock.calls.map(([sql]) => sql);
  return { svc, query, transaction, record, sqls, state };
}

describe('BookingAckService.acknowledge', () => {
  it('don da xac nhan dang cho: nhan, ghi audit va tra nguoi nhan', async () => {
    const { svc, query, transaction, record } = service();
    const ack = await svc.acknowledge(ACTOR, BOOKING);

    expect(transaction).toHaveBeenCalledTimes(1);
    expect(ack).toEqual({
      bookingId: BOOKING,
      acknowledgedAt: ACK_AT,
      acknowledgedBy: { id: STAFF, displayName: 'Le tan 1' },
    });
    const [selectSql, selectParams] = query.mock.calls[0];
    expect(selectSql).toMatch(/WHERE id = \$1 AND hotel_id = \$2 FOR UPDATE/);
    expect(selectParams).toEqual([BOOKING, HOTEL]);
    const update = query.mock.calls.find(([sql]) =>
      sql.includes('UPDATE booking_acks'),
    );
    expect(update?.[0]).toContain("status = 'waiting'");
    expect(update?.[1]).toEqual([BOOKING, STAFF]);
    expect(record).toHaveBeenCalledTimes(1);
    expect(record).toHaveBeenCalledWith(expect.anything(), {
      hotelId: HOTEL,
      actorId: STAFF,
      action: 'booking.acknowledged',
      target: { type: 'booking', id: BOOKING },
      details: { waitedSeconds: 30, via: 'button' },
    });
  });

  it('khong tu ghi outbox: chi trigger trong database lo viec do', async () => {
    const { svc, sqls } = service();
    await svc.acknowledge(ACTOR, BOOKING);
    expect(sqls().some((sql) => /outbox/i.test(sql))).toBe(false);
  });

  it('bam lan hai (idempotent): van thanh cong, khong ghi audit lai', async () => {
    const { svc, record } = service();
    const first = await svc.acknowledge(ACTOR, BOOKING);
    const second = await svc.acknowledge(ACTOR, BOOKING);
    expect(second).toEqual(first);
    expect(record).toHaveBeenCalledTimes(1);
  });

  it('nguoi bam sau nhan lai ten nguoi da nhan truoc', async () => {
    const { svc, record } = service({
      waiting: false,
      acknowledgedBy: { staffId: FIRST_STAFF, displayName: 'Le tan truoc' },
    });
    const ack = await svc.acknowledge(ACTOR, BOOKING);
    expect(ack.acknowledgedBy).toEqual({
      id: FIRST_STAFF,
      displayName: 'Le tan truoc',
    });
    expect(record).not.toHaveBeenCalled();
  });

  it('don cua khach san khac thi bao khong tim thay, khong dong vao booking_acks', async () => {
    const { svc, query, record, sqls } = service();
    await expect(
      svc.acknowledge({ hotelId: OTHER_HOTEL, staffId: STAFF }, BOOKING),
    ).rejects.toBeInstanceOf(NotFoundException);
    expect(query.mock.calls[0][1]).toEqual([BOOKING, OTHER_HOTEL]);
    expect(sqls().some((sql) => sql.includes('booking_acks'))).toBe(false);
    expect(record).not.toHaveBeenCalled();
  });

  it('khong co don thi bao khong tim thay', async () => {
    const { svc } = service({ status: null });
    await expect(svc.acknowledge(ACTOR, BOOKING)).rejects.toBeInstanceOf(
      NotFoundException,
    );
  });

  it.each(['held', 'cancelled', 'expired'])(
    'don o trang thai %s thi bao xung dot, khong nhan',
    async (status) => {
      const { svc, sqls, record } = service({ status });
      await expect(svc.acknowledge(ACTOR, BOOKING)).rejects.toBeInstanceOf(
        ConflictException,
      );
      expect(sqls().some((sql) => sql.includes('booking_acks'))).toBe(false);
      expect(record).not.toHaveBeenCalled();
    },
  );

  it('don giu cho bao chua xac nhan', async () => {
    const { svc } = service({ status: 'held' });
    await expect(svc.acknowledge(ACTOR, BOOKING)).rejects.toThrow(
      'chưa được xác nhận',
    );
  });

  it('don khong can bam nhan (khong co dong booking_acks) thi bao xung dot', async () => {
    const { svc } = service({ waiting: false, hasAck: false });
    await expect(svc.acknowledge(ACTOR, BOOKING)).rejects.toThrow(
      'không cần bấm nhận',
    );
  });
});

describe('BookingAckService.markAcknowledged', () => {
  it('khong con cho thi khong lam gi', async () => {
    const { query, record } = service({ waiting: false });
    const svc = new BookingAckService(
      {} as DatabaseService,
      { record } as unknown as AuditService,
    );
    await svc.markAcknowledged(
      { query } as unknown as pg.PoolClient,
      ACTOR,
      BOOKING,
      'checked_in',
    );
    expect(record).not.toHaveBeenCalled();
  });

  it('ghi dung nguon nhan vao audit', async () => {
    const { query, record } = service();
    const svc = new BookingAckService(
      {} as DatabaseService,
      { record } as unknown as AuditService,
    );
    await svc.markAcknowledged(
      { query } as unknown as pg.PoolClient,
      ACTOR,
      BOOKING,
      'room_assigned',
    );
    expect(record).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        details: { waitedSeconds: 30, via: 'room_assigned' },
      }),
    );
  });
});
