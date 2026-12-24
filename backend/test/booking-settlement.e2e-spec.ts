import { randomUUID } from 'node:crypto';
import { BadRequestException } from '@nestjs/common';
import { Test, TestingModule } from '@nestjs/testing';
import pg from 'pg';
import { BookingModule } from '../src/booking/booking.module.js';
import { BookingService } from '../src/booking/booking.service.js';
import { DatabaseModule } from '../src/database/database.module.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const HOTEL = '00000000-0000-4000-8000-00000000000a';
const OTHER_HOTEL = '00000000-0000-4000-8000-00000000000b';
const ACTOR = {
  hotelId: HOTEL,
  staffId: '00000000-0000-4000-8000-0000000000a1',
};
const OTHER_ACTOR = {
  hotelId: OTHER_HOTEL,
  staffId: '00000000-0000-4000-8000-0000000000b1',
};

let database: TestDatabase;
let pool: pg.Pool;
let moduleRef: TestingModule;
let bookings: BookingService;
let typeId: string;
let room101: string;
let room102: string;

const past = (time: string) => new Date(`2026-11-15T${time}:00+07:00`);
const hours = (n: number) => new Date(Date.now() + n * 3_600_000);

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  moduleRef = await Test.createTestingModule({
    imports: [DatabaseModule, BookingModule],
  }).compile();
  bookings = moduleRef.get(BookingService);
}, 60_000);

afterAll(async () => {
  await moduleRef?.close();
  await database?.drop();
});

beforeEach(async () => {
  await database.clear();
  await pool.query(
    `INSERT INTO hotels (id, name) VALUES ($1, 'A'), ($2, 'B')`,
    [HOTEL, OTHER_HOTEL],
  );
  await pool.query(
    `INSERT INTO staff (id, hotel_id, code, display_name, role, password_hash)
     VALUES ($1, $2, 'LT', 'LT', 'receptionist', 'x'), ($3, $4, 'LT', 'LT', 'receptionist', 'x')`,
    [ACTOR.staffId, HOTEL, OTHER_ACTOR.staffId, OTHER_HOTEL],
  );
  await pool.query(
    `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, commission_bps,
       service_fee_vnd, settlement_cycle, free_cancel_minutes)
     VALUES ($1, 'g2j', '2026-01-01', 1620, 3000, 'semi_monthly', 0),
            ($1, 'ez_agoda', '2026-01-01', NULL, NULL, NULL, 2880)`,
    [HOTEL],
  );
  const types = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard') RETURNING id`,
    [HOTEL],
  );
  typeId = types.rows[0].id;
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     VALUES ($1, $2, '101'), ($1, $2, '102') RETURNING id`,
    [HOTEL, typeId],
  );
  [room101, room102] = rows.map((r) => r.id);
});

interface Order {
  channel?: string;
  /** Giá thật, khách sạn giảm, kênh giảm. */
  money?: [number, number | null, number | null] | null;
  nonRefundable?: boolean;
  nickname?: string;
  from?: Date;
  to?: Date;
  room?: string | null;
}

/** Ví dụ của Richard: phòng 200k, khách sạn giảm 10k, G2J giảm 20k. */
async function order(o: Order = {}) {
  const money = o.money === undefined ? [200_000, 10_000, 20_000] : o.money;
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, non_refundable, guest_nickname,
       list_price_vnd, hotel_discount_vnd, channel_discount_vnd)
     VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id`,
    [
      HOTEL,
      o.channel ?? 'g2j',
      o.nonRefundable ?? false,
      o.nickname ?? null,
      ...(money ?? [null, null, null]),
    ],
  );
  const bookingId = rows[0].id;
  const stays = await pool.query<{ id: string }>(
    `INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
     VALUES ($1, $2, $3, $4, 'hour', $5, $6) RETURNING id`,
    [
      HOTEL,
      bookingId,
      typeId,
      o.room === undefined ? room101 : o.room,
      o.from ?? past('19:00'),
      o.to ?? past('20:00'),
    ],
  );
  return { bookingId, stayId: stays.rows[0].id };
}

const checkIn = (stayId: string, time: Date) =>
  pool.query(
    `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE id = $1`,
    [stayId, time],
  );
async function stayed(o: Order = {}) {
  const ids = await order(o);
  await checkIn(ids.stayId, past('19:00'));
  await pool.query(
    `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
    [ids.stayId, past('20:00')],
  );
  return ids;
}
const noShow = (stayId: string) =>
  pool.query(`UPDATE booking_rooms SET status = 'no_show' WHERE id = $1`, [
    stayId,
  ]);
const cancelAt = (bookingId: string, time: Date) =>
  pool.query(
    `UPDATE bookings SET status = 'cancelled', cancelled_at = $2 WHERE id = $1`,
    [bookingId, time],
  );

async function pay(
  bookingId: string,
  kind: string,
  amount: number,
  correctsId: string | null = null,
  requestId: string = randomUUID(),
): Promise<string> {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO payments (hotel_id, booking_id, kind, method, amount_vnd, corrects_id, request_id)
     VALUES ($1, $2, $3, 'cash', $4, $5, $6) RETURNING id`,
    [HOTEL, bookingId, kind, amount, correctsId, requestId],
  );
  return rows[0].id;
}

async function settlement(bookingId: string) {
  const { rows } = await pool.query(
    `SELECT state, settle_on::text, commission_base_vnd::int AS base,
       commission_vnd::int AS commission, service_fee_vnd::int AS fee,
       channel_net_vnd::int AS net, invoice_total_vnd::int AS invoice
     FROM booking_settlement WHERE booking_id = $1`,
    [bookingId],
  );
  return rows[0];
}

describe('đối soát', () => {
  it('khách trả 170k qua kênh: hoa hồng và hoá đơn tính trên 190k', async () => {
    const { bookingId } = await stayed();
    const { rows } = await pool.query(
      'SELECT guest_total_vnd::int AS paid FROM bookings WHERE id = $1',
      [bookingId],
    );
    expect(rows[0].paid).toBe(170_000);
    expect(await settlement(bookingId)).toEqual({
      state: 'counted',
      settle_on: '2026-11-15',
      base: 190_000,
      commission: 30_780,
      fee: 0,
      net: 159_220,
      invoice: 190_000,
    });
  });

  it('tiền ở thêm thu tại quầy không bị tính hoa hồng', async () => {
    const { bookingId } = await stayed();
    await pay(bookingId, 'extra', 50_000);
    expect(await settlement(bookingId)).toMatchObject({
      commission: 30_780,
      fee: 0,
      net: 159_220,
      invoice: 240_000,
    });
  });

  it('khách trả tại khách sạn: có phí dịch vụ, khách sạn nợ lại kênh', async () => {
    const { bookingId } = await stayed();
    await pay(bookingId, 'booking', 170_000);
    // 190.000 - 170.000 - 30.780 - 3.000
    expect(await settlement(bookingId)).toMatchObject({
      fee: 3_000,
      net: -13_780,
    });
  });

  it('chưa biết ai chịu phần giảm, hoặc chưa biết hoa hồng, thì không đoán', async () => {
    const unknown = await stayed({ money: [200_000, null, null] });
    expect(await settlement(unknown.bookingId)).toMatchObject({
      state: 'needs_review',
      commission: null,
      net: null,
      invoice: null,
    });
    const agoda = await stayed({ channel: 'ez_agoda', room: room102 });
    expect(await settlement(agoda.bookingId)).toMatchObject({
      state: 'counted',
      commission: null,
      net: null,
    });
  });

  it('giảm nhiều hơn giá phòng thì từ chối', async () => {
    await expect(
      order({ money: [100_000, 60_000, 50_000] }),
    ).rejects.toMatchObject({ constraint: 'bookings_discount_within_price' });
  });

  it('điều khoản mới không làm dịch booking của kỳ cũ', async () => {
    const { bookingId } = await stayed();
    await pool.query(
      `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, commission_bps)
       VALUES ($1, 'g2j', '2026-12-01', 2000)`,
      [HOTEL],
    );
    expect((await settlement(bookingId)).commission).toBe(30_780);
  });
});

describe('huỷ và không đến', () => {
  it('đơn không hoàn tiền vẫn tính công nợ khi huỷ hoặc không đến', async () => {
    const cancelled = await order({ nonRefundable: true });
    await cancelAt(cancelled.bookingId, past('10:00'));
    const missing = await order({ nonRefundable: true });
    await noShow(missing.stayId);
    for (const { bookingId } of [cancelled, missing]) {
      expect(await settlement(bookingId)).toMatchObject({
        state: 'counted',
        settle_on: '2026-11-15',
        net: 159_220,
      });
    }
  });

  it('khách sạn tự huỷ đơn không hoàn tiền thì kênh không còn nợ', async () => {
    const setBy = (id: string, by: string | null) =>
      pool.query('UPDATE bookings SET cancelled_by = $2 WHERE id = $1', [
        id,
        by,
      ]);
    const { bookingId } = await order({ nonRefundable: true });
    await expect(setBy(bookingId, 'hotel')).rejects.toMatchObject({
      constraint: 'bookings_cancelled_by_status',
    });
    // Huỷ sau giờ vào: vẫn không tính, vì bên huỷ là khách sạn.
    await cancelAt(bookingId, past('19:01'));
    for (const [by, state] of [
      ['guest', 'counted'],
      ['hotel', 'not_counted'],
      [null, 'counted'],
    ] as const) {
      await setBy(bookingId, by);
      expect((await settlement(bookingId)).state).toBe(state);
    }
    // Khách sạn huỷ mà còn giữ tiền khách: người phải xem. Hoàn hết thì không tính.
    await setBy(bookingId, 'hotel');
    const paid = await pay(bookingId, 'booking', 170_000);
    expect(await settlement(bookingId)).toMatchObject({
      state: 'needs_review',
      net: null,
    });
    await pay(bookingId, 'booking', -170_000, paid);
    expect((await settlement(bookingId)).state).toBe('not_counted');
    // Khoản thu thêm cũng là tiền của khách: không được lặng lẽ biến mất.
    const extra = await pay(bookingId, 'extra', 50_000);
    expect((await settlement(bookingId)).state).toBe('needs_review');
    await pay(bookingId, 'extra', -50_000, extra);
    expect((await settlement(bookingId)).state).toBe('not_counted');
    // Huỷ sớm mà còn giữ tiền: đơn không hoàn tiền vẫn phải xem, đơn thường thì như trước.
    for (const [nonRefundable, state] of [
      [true, 'needs_review'],
      [false, 'not_counted'],
    ] as const) {
      const early = await order({ nonRefundable });
      await pay(early.bookingId, 'booking', 170_000);
      await cancelAt(early.bookingId, past('10:00'));
      await setBy(early.bookingId, 'hotel');
      expect((await settlement(early.bookingId)).state).toBe(state);
    }
  });

  it('Zalo, Facebook, kênh nhắn tin thêm sau không hoàn tiền: chưa thu thì không tính, thu rồi mới tính', async () => {
    await pool.query(
      `INSERT INTO channels (code, name, is_messaging) VALUES ('tiktok', 'TikTok', true)
       ON CONFLICT DO NOTHING`,
    );
    for (const channel of ['zalo', 'facebook', 'tiktok']) {
      const cancelled = await order({ channel, nonRefundable: true });
      await cancelAt(cancelled.bookingId, past('19:01'));
      const missing = await order({ channel, nonRefundable: true });
      await noShow(missing.stayId);
      for (const { bookingId } of [cancelled, missing]) {
        expect(await settlement(bookingId)).toMatchObject({
          state: 'not_counted',
          invoice: null,
        });
        const paid = await pay(bookingId, 'booking', 50_000);
        expect(await settlement(bookingId)).toMatchObject({
          state: 'counted',
          invoice: 190_000,
        });
        await pay(bookingId, 'booking', -50_000, paid);
        expect((await settlement(bookingId)).state).toBe('not_counted');
        await pay(bookingId, 'extra', 20_000);
        expect((await settlement(bookingId)).state).toBe('needs_review');
      }
    }
    // Đã ở mà chưa thu thì vẫn là doanh thu.
    const guest = await stayed({ channel: 'zalo', nonRefundable: true });
    expect((await settlement(guest.bookingId)).state).toBe('counted');
    // Một phòng ở, một phòng không đến: người phải xem.
    await pool.query(
      `INSERT INTO booking_rooms (hotel_id, booking_id, room_type_id, room_id, stay_type,
         starts_at, ends_at)
       VALUES ($1, $2, $3, $4, 'hour', $5, $6)`,
      [HOTEL, guest.bookingId, typeId, room102, past('19:00'), past('20:00')],
    );
    await pool.query(
      `UPDATE booking_rooms SET status = 'no_show'
       WHERE booking_id = $1 AND status = 'reserved'`,
      [guest.bookingId],
    );
    expect((await settlement(guest.bookingId)).state).toBe('needs_review');
    await pay(guest.bookingId, 'booking', 100_000);
    expect((await settlement(guest.bookingId)).state).toBe('counted');
  });

  it('kênh nhắn tin theo cờ của kênh: kênh mới không cờ thì như kênh thường', async () => {
    await pool.query(
      `INSERT INTO channels (code, name, is_messaging)
       VALUES ('tiktok', 'TikTok', true), ('kenh_thuong', 'Kênh thường', false)
       ON CONFLICT DO NOTHING`,
    );
    // Mỗi kênh một phòng riêng: đơn đã ở vẫn chiếm phòng trong khung giờ đó.
    const states = async (channel: string) => {
      const { rows } = await pool.query<{ id: string }>(
        `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3) RETURNING id`,
        [HOTEL, typeId, `M-${channel.toUpperCase().replaceAll('_', '-')}`],
      );
      const room = rows[0].id;
      const cancelled = await order({ channel, nonRefundable: true, room });
      await cancelAt(cancelled.bookingId, past('19:01'));
      const missing = await order({ channel, nonRefundable: true, room });
      await noShow(missing.stayId);
      const plainCancel = await order({ channel, room });
      await cancelAt(plainCancel.bookingId, past('19:01'));
      const guest = await stayed({ channel, room });
      return Promise.all(
        [cancelled, missing, plainCancel, guest].map(({ bookingId }) =>
          settlement(bookingId),
        ),
      );
    };
    const zalo = await states('zalo');
    expect(zalo.map((s) => s.state)).toEqual([
      'not_counted',
      'not_counted',
      'not_counted',
      'counted',
    ]);
    expect(await states('tiktok')).toEqual(zalo);
    // Không phải kênh nhắn tin: đơn không hoàn tiền huỷ hay không đến vẫn tính.
    expect((await states('kenh_thuong')).map((s) => s.state)).toEqual([
      'counted',
      'counted',
      'needs_review',
      'counted',
    ]);
  });

  it('đơn thường mà khách không đến thì chờ người quyết định', async () => {
    const { bookingId, stayId } = await order();
    expect((await settlement(bookingId)).state).toBe('open');
    await noShow(stayId);
    expect(await settlement(bookingId)).toMatchObject({
      state: 'needs_review',
      net: null,
    });
  });

  it('hạn huỷ theo kênh: G2J tới giờ vào, Agoda trước 48 giờ', async () => {
    const stateAfterCancel = async (channel: string, time: Date) => {
      const { bookingId } = await order({ channel });
      await cancelAt(bookingId, time);
      return (await settlement(bookingId)).state;
    };
    expect(await stateAfterCancel('g2j', past('18:59'))).toBe('not_counted');
    expect(await stateAfterCancel('g2j', past('19:01'))).toBe('needs_review');
    expect(await stateAfterCancel('ez_agoda', past('18:59'))).toBe(
      'needs_review',
    );
    const twoDaysBefore = new Date('2026-11-13T18:59:00+07:00');
    expect(await stateAfterCancel('ez_agoda', twoDaysBefore)).toBe(
      'not_counted',
    );
  });
});

describe('sổ thu tiền', () => {
  it('không sửa, không xoá, bấm hai lần không ghi trùng', async () => {
    const { bookingId } = await order();
    const requestId = randomUUID();
    await pay(bookingId, 'extra', 50_000, null, requestId);
    await expect(
      pay(bookingId, 'extra', 50_000, null, requestId),
    ).rejects.toMatchObject({ code: '23505' });
    const blocked = { constraint: 'payments_append_only' };
    await expect(
      pool.query('UPDATE payments SET amount_vnd = 1'),
    ).rejects.toMatchObject(blocked);
    await expect(pool.query('DELETE FROM payments')).rejects.toMatchObject(
      blocked,
    );
  });

  it('hoàn tiền phải trỏ về khoản gốc và không vượt số đã thu', async () => {
    const { bookingId } = await order();
    const original = await pay(bookingId, 'extra', 50_000);
    await expect(pay(bookingId, 'extra', -10_000)).rejects.toMatchObject({
      code: '23514',
    });
    const results = await Promise.allSettled(
      [1, 2, 3].map(() => pay(bookingId, 'extra', -25_000, original)),
    );
    expect(results.filter((r) => r.status === 'fulfilled')).toHaveLength(2);
    expect(results.find((r) => r.status === 'rejected')).toMatchObject({
      reason: { constraint: 'payments_over_corrected' },
    });
  });
});

describe('tên khách', () => {
  const hold = (guest: { guestNickname?: string; guestFullName?: string }) =>
    bookings.hold(ACTOR, {
      channelCode: 'direct',
      rooms: [
        {
          roomTypeId: typeId,
          stayType: 'hour',
          startsAt: hours(24),
          endsAt: hours(26),
        },
      ],
      ...guest,
    });

  it('họ tên lưu chữ thường, sửa thẳng trong database được', async () => {
    const { bookingId } = await hold({ guestFullName: ' Nguyen Van Mau ' });
    await pool.query(
      `UPDATE bookings SET guest_full_name = 'Nguyễn Văn Mẫu' WHERE id = $1`,
      [bookingId],
    );
    const { rows } = await pool.query(
      'SELECT guest_full_name FROM bookings WHERE id = $1',
      [bookingId],
    );
    expect(rows[0].guest_full_name).toBe('Nguyễn Văn Mẫu');
    await expect(
      pool.query(
        `UPDATE bookings SET guest_full_name = 'Mau 0900000000' WHERE id = $1`,
        [bookingId],
      ),
    ).rejects.toMatchObject({ constraint: 'bookings_full_name_no_phone' });
  });

  it('không nhận số điện thoại trong họ tên', async () => {
    for (const phone of ['0900 000 000', '０９００ ０００ ０００']) {
      await expect(
        hold({ guestFullName: 'Mau ' + phone }),
        phone,
      ).rejects.toThrow(BadRequestException);
    }
  });
});

describe('ở thêm', () => {
  it('booking mới của cùng khách được gợi ý đúng phòng đang ở', async () => {
    const period = { from: hours(-20), to: hours(1) };
    const current = await order({ ...period, nickname: 'Gau Truc' });
    await checkIn(current.stayId, hours(-20));
    await order({ ...period, nickname: 'nguoi khac', room: room102 });
    const next = await order({
      nickname: 'gau  truc',
      room: null,
      from: hours(3),
      to: hours(25),
    });
    expect(await bookings.suggestRooms(HOTEL, next.stayId)).toEqual([
      { roomId: room101, roomCode: '101' },
    ]);
    // Phòng đó đã hứa cho người khác thì không gợi ý nữa.
    await order({ from: hours(4), to: hours(6) });
    expect(await bookings.suggestRooms(HOTEL, next.stayId)).toEqual([]);
  });
});
