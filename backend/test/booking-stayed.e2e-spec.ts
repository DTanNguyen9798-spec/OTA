// "Khách đã ở xong" (POST /booking-rooms/:id/stayed): lượt đã xác nhận, giờ ra đã qua mà quầy
// quên bấm nhận phòng (câu 98: A). Chọn phòng, ghi lý do; giờ vào/ra lấy theo đơn, kỳ đối soát
// theo giờ ra hẹn; kỳ đã khoá thì chặn. Chỉ Chủ, Quản lý.
import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import type { StayState } from '../src/booking/front-desk.service.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';
const NICKNAME = 'Gau Truc';
const REASON = 'Quay quen bam nhan phong';

interface Hotel {
  id: string;
  staff: Record<string, string>;
  tokens: Record<string, string>;
  types: Record<string, string>;
  rooms: Record<string, string>;
}

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let a: Hotel;
let b: Hotel;

const inMinutes = (minutes: number) =>
  new Date(Date.now() + minutes * 60_000).toISOString();
const ago = (minutes: number) => new Date(Date.now() - minutes * 60_000);
const at = (s: string) => new Date(`${s}+07:00`);

const post = (token: string | undefined, path: string, body?: object) => {
  const call = request(app.getHttpServer()).post(path);
  if (token) call.set('Authorization', `Bearer ${token}`);
  return body ? call.send(body) : call;
};
const act = (hotel: Hotel, stayId: string, action: string, body?: object) =>
  post(hotel.tokens.LT, `/booking-rooms/${stayId}/${action}`, body);
const stayed = (
  token: string | undefined,
  stayId: string,
  roomId: string,
  over: object = {},
) =>
  post(token, `/booking-rooms/${stayId}/stayed`, {
    roomId,
    reason: REASON,
    confirmEndedPeriod: true,
    ...over,
  });

/** Đơn đã xác nhận qua API, chưa xếp phòng. Phút tính từ bây giờ. */
async function booked(
  hotel: Hotel,
  from: number,
  to: number,
  { type = 'STANDARD', channel = 'zalo' } = {},
) {
  const held = await post(hotel.tokens.LT, '/bookings', {
    channelCode: channel,
    guestNickname: NICKNAME,
    rooms: [
      {
        roomTypeId: hotel.types[type],
        stayType: 'hour',
        startsAt: inMinutes(from),
        endsAt: inMinutes(to),
      },
    ],
    // Giờ lùi có thể rơi vào kỳ đã qua (chạy test lúc nửa đêm ngày 1, 16).
    confirmEndedPeriod: true,
  }).expect(201);
  const bookingId = (held.body as { bookingId: string }).bookingId;
  await post(hotel.tokens.LT, `/bookings/${bookingId}/confirm`).expect(200);
  return { bookingId, stayId: await stayOf(bookingId) };
}

const stayOf = async (bookingId: string) =>
  (
    await pool.query<{ id: string }>(
      'SELECT id FROM booking_rooms WHERE booking_id = $1',
      [bookingId],
    )
  ).rows[0].id;

/**
 * Đơn ghi thẳng vào database (giờ ở quá khứ xa, kênh có mã đơn), lượt `reserved`. `room` thì
 * đã xếp phòng. Giá 300.000đ, không giảm.
 */
async function insertBooking(
  hotel: Hotel,
  from: Date,
  to: Date,
  { channel = 'g2j', room }: { channel?: string; room?: string } = {},
) {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, confirmed_at, guest_nickname,
       list_price_vnd, hotel_discount_vnd, channel_discount_vnd, external_code)
     VALUES ($1, $2, $3, $4, 300000, 0, 0, $5) RETURNING id`,
    [
      hotel.id,
      channel,
      new Date(from.getTime() - 3_600_000),
      NICKNAME,
      `G${randomUUID().slice(0, 8).toUpperCase()}`,
    ],
  );
  const { rows: stays } = await pool.query<{ id: string }>(
    `INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
     VALUES ($1, $2, $3, $4, 'hour', $5, $6) RETURNING id`,
    [
      hotel.id,
      rows[0].id,
      hotel.types.STANDARD,
      room ? hotel.rooms[room] : null,
      from,
      to,
    ],
  );
  return { bookingId: rows[0].id, stayId: stays[0].id };
}

/** Lượt của khách khác đã ở trong phòng, giờ thật `in`–`out`. */
async function pastGuest(
  hotel: Hotel,
  room: string,
  from: Date,
  to: Date,
  checkedIn: Date,
  checkedOut: Date | null,
) {
  const stay = await insertBooking(hotel, from, to, {
    channel: 'zalo',
    room,
  });
  await pool.query(
    `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE id = $1`,
    [stay.stayId, checkedIn],
  );
  if (checkedOut) {
    await pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', checked_out_at = $2 WHERE id = $1`,
      [stay.stayId, checkedOut],
    );
  }
  return stay;
}

const stayRow = async (stayId: string) =>
  (
    await pool.query<{
      status: string;
      roomId: string | null;
      startsAt: Date;
      endsAt: Date;
      checkedInAt: Date | null;
      checkedOutAt: Date | null;
    }>(
      `SELECT status, room_id AS "roomId", starts_at AS "startsAt", ends_at AS "endsAt",
         checked_in_at AS "checkedInAt", checked_out_at AS "checkedOutAt"
       FROM booking_rooms WHERE id = $1`,
      [stayId],
    )
  ).rows[0];

const stayedRows = async () =>
  (
    await pool.query<{
      hotel_id: string;
      actor_id: string;
      target_id: string;
      details: Record<string, unknown>;
    }>(
      `SELECT hotel_id, actor_id, target_id, details FROM audit_log
       WHERE action = 'booking.stay_completed' ORDER BY id`,
    )
  ).rows;

const outboxTypes = async (bookingId: string) =>
  (
    await pool.query<{ type: string }>(
      'SELECT type FROM outbox_events WHERE booking_id = $1 ORDER BY id',
      [bookingId],
    )
  ).rows.map((r) => r.type);

const settlement = async (bookingId: string) =>
  (
    await pool.query<{
      state: string;
      settleOn: string;
      channelNetVnd: string | null;
    }>(
      `SELECT state, settle_on::text AS "settleOn", channel_net_vnd AS "channelNetVnd"
       FROM booking_settlement WHERE booking_id = $1`,
      [bookingId],
    )
  ).rows[0];

/** Số đếm tồn phòng phải khớp với tính lại từ đầu. */
async function expectInventoryExact() {
  const { rows } = await pool.query(
    `WITH real AS (
       SELECT COALESCE(r.room_type_id, br.room_type_id) AS t, b AS block,
         count(DISTINCT COALESCE(br.room_id, br.id)) AS n
       FROM booking_rooms br LEFT JOIN rooms r ON r.id = br.room_id,
         blocks_of(br.occupied) AS b
       WHERE br.status IN ('reserved', 'checked_in', 'checked_out')
       GROUP BY 1, 2
     )
     SELECT * FROM real FULL JOIN room_availability a
       ON a.room_type_id = real.t AND a.block_start = real.block
     WHERE COALESCE(real.n, 0) <> COALESCE(a.booked + a.held, 0)`,
  );
  expect(rows).toEqual([]);
  // Không block nào vượt số phòng (CHECK trong database, kiểm lại cho chắc).
  const { rows: over } = await pool.query(
    `SELECT 1 FROM room_availability
     WHERE booked + held + blocked > total_rooms
       AND block_start >= date_bin('30 minutes', now(), 'epoch'::timestamptz)`,
  );
  expect(over).toEqual([]);
}

async function addHotel(code: string, passwordHash: string): Promise<Hotel> {
  const { rows } = await pool.query<{ id: string }>(
    'INSERT INTO hotels (name, code) VALUES ($1, $1) RETURNING id',
    [code],
  );
  const id = rows[0].id;
  const staff = await pool.query<{ id: string; code: string }>(
    `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
     SELECT $1, c, c, r, $2, false FROM (VALUES
       ('CHU', 'owner'), ('QL', 'manager'), ('LT', 'receptionist'), ('KT', 'accountant')
     ) AS t (c, r) RETURNING id, code`,
    [id, passwordHash],
  );
  const types = await pool.query<{ id: string; code: string }>(
    `INSERT INTO room_types (hotel_id, code, name)
     VALUES ($1, 'STANDARD', 'Standard'), ($1, 'DELUXE', 'Deluxe') RETURNING id, code`,
    [id],
  );
  const typeIds = Object.fromEntries(types.rows.map((r) => [r.code, r.id]));
  const rooms = await pool.query<{ id: string; code: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code)
     VALUES ($1, $2, '102'), ($1, $2, '202'), ($1, $3, '101') RETURNING id, code`,
    [id, typeIds.STANDARD, typeIds.DELUXE],
  );
  // 15% hoa hồng, không phí: đơn 300.000đ khách chưa trả đồng nào thì kênh nợ 255.000đ.
  await pool.query(
    `INSERT INTO channel_terms (hotel_id, channel_code, effective_from, commission_bps,
       service_fee_vnd, settlement_cycle, free_cancel_minutes)
     VALUES ($1, 'g2j', '2026-01-01', 1500, 0, 'semi_monthly', 0)`,
    [id],
  );
  const tokens: Record<string, string> = {};
  for (const staffCode of ['CHU', 'QL', 'LT', 'KT']) {
    const response = await request(app.getHttpServer())
      .post('/auth/login')
      .send({ hotelCode: code, staffCode, password: PASSWORD })
      .expect(200);
    tokens[staffCode] = (response.body as { token: string }).token;
  }
  return {
    id,
    staff: Object.fromEntries(staff.rows.map((r) => [r.code, r.id])),
    tokens,
    types: typeIds,
    rooms: Object.fromEntries(rooms.rows.map((r) => [r.code, r.id])),
  };
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const { AppModule } = await import('../src/app.module.js');
  const hasher = new PasswordHasher({ logN: 10 });
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();
  const passwordHash = await hasher.hash(PASSWORD);
  a = await addHotel('KSA', passwordHash);
  b = await addHotel('KSB', passwordHash);
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

beforeEach(async () => {
  await pool.query(`
    ALTER TABLE audit_log DISABLE TRIGGER audit_log_append_only;
    TRUNCATE bookings, room_availability, room_block_usage, audit_log, outbox_events,
      settlement_locks CASCADE;
    ALTER TABLE audit_log ENABLE TRIGGER audit_log_append_only;
    UPDATE hotels SET cleaning_minutes = 0;`);
});

afterEach(async () => {
  vi.restoreAllMocks();
  await expectInventoryExact();
});

describe('phân quyền', () => {
  it('Chủ, Quản lý chốt được; Lễ tân, Kế toán bị chặn và không đổi gì', async () => {
    const first = await booked(a, -180, -60);
    const before = await stayRow(first.stayId);
    for (const role of ['LT', 'KT']) {
      await stayed(a.tokens[role], first.stayId, a.rooms['102']).expect(403);
    }
    expect(await stayRow(first.stayId)).toEqual(before);
    await stayed(a.tokens.QL, first.stayId, a.rooms['102']).expect(200);
    const second = await booked(a, -180, -60);
    await stayed(a.tokens.CHU, second.stayId, a.rooms['202']).expect(200);
    expect((await stayedRows()).map((r) => r.actor_id)).toEqual([
      a.staff.QL,
      a.staff.CHU,
    ]);
  });

  it('chưa đăng nhập 401; lượt khách sạn khác 404; phòng khách sạn khác 400', async () => {
    const mine = await booked(a, -180, -60);
    const other = await booked(b, -180, -60);
    await stayed(undefined, mine.stayId, a.rooms['102']).expect(401);
    await stayed(a.tokens.CHU, other.stayId, b.rooms['102']).expect(404);
    await stayed(a.tokens.CHU, mine.stayId, b.rooms['102']).expect(400);
    expect((await stayRow(mine.stayId)).status).toBe('reserved');
    expect((await stayRow(other.stayId)).status).toBe('reserved');
    expect(await stayedRows()).toEqual([]);
  });

  it('Quản lý bị hạ xuống Lễ tân trong lúc chờ khoá: 403, không ghi gì', async () => {
    const stay = await booked(a, -180, -60);
    const before = await stayRow(stay.stayId);
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(
        'SELECT 1 FROM staff WHERE id = $1 FOR NO KEY UPDATE',
        [a.staff.QL],
      );
      await client.query(
        `UPDATE staff SET role = 'receptionist' WHERE id = $1`,
        [a.staff.QL],
      );
      const { rows } = await client.query<{ pid: number }>(
        'SELECT pg_backend_pid() AS pid',
      );
      const pending = stayed(a.tokens.QL, stay.stayId, a.rooms['102']).then(
        (r) => r,
      );
      await vi.waitFor(
        async () => {
          const blocked = await pool.query(
            'SELECT 1 FROM pg_stat_activity WHERE $1 = ANY(pg_blocking_pids(pid))',
            [rows[0].pid],
          );
          expect(blocked.rows).toHaveLength(1);
        },
        { timeout: 3_000, interval: 20 },
      );
      await client.query('COMMIT');
      expect((await pending).status).toBe(403);
    } finally {
      await client.query('ROLLBACK');
      client.release();
      await pool.query(`UPDATE staff SET role = 'manager' WHERE id = $1`, [
        a.staff.QL,
      ]);
    }
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await stayedRows()).toEqual([]);
  });
});

describe('bắt buộc phòng và lý do', () => {
  it('thiếu phòng, thiếu lý do, gửi giờ vào/ra thì 400', async () => {
    const stay = await booked(a, -180, -60);
    await post(a.tokens.CHU, `/booking-rooms/${stay.stayId}/stayed`, {
      reason: REASON,
    }).expect(400);
    for (const over of [
      { reason: '' },
      { reason: '   ' },
      { endsAt: inMinutes(-30) },
    ]) {
      await stayed(a.tokens.CHU, stay.stayId, a.rooms['102'], over).expect(
        400,
      );
    }
    expect((await stayRow(stay.stayId)).status).toBe('reserved');
  });
});

describe('chốt lượt quên nhận phòng', () => {
  it('giờ vào/ra lấy theo đơn, phòng đã chọn, nhật ký có lý do; trigger ghi outbox', async () => {
    const stay = await booked(a, -180, -60);
    const before = await stayRow(stay.stayId);
    const response = await stayed(a.tokens.QL, stay.stayId, a.rooms['102'], {
      reason: `  ${REASON}  `,
    }).expect(200);
    const body = response.body as StayState;
    expect(body.status).toBe('checked_out');
    expect(body.roomId).toBe(a.rooms['102']);
    const after = await stayRow(stay.stayId);
    expect(after).toEqual({
      ...before,
      status: 'checked_out',
      roomId: a.rooms['102'],
      checkedInAt: before.startsAt,
      checkedOutAt: before.endsAt,
    });
    const rows = await stayedRows();
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      hotel_id: a.id,
      actor_id: a.staff.QL,
      target_id: stay.bookingId,
      details: {
        bookingRoomId: stay.stayId,
        reason: REASON,
        roomId: a.rooms['102'],
        fromRoomId: null,
        startsAt: before.startsAt.toISOString(),
        endsAt: before.endsAt.toISOString(),
      },
    });
    // Không ghi tên khách vào nhật ký.
    expect(JSON.stringify(rows[0].details)).not.toContain(NICKNAME);
    // Code không tự ghi outbox: chỉ có sự kiện trigger ghi khi đổi trạng thái.
    expect(await outboxTypes(stay.bookingId)).toContain('booking.checked_out');
    expect(await outboxTypes(stay.bookingId)).not.toContain(
      'booking.checked_in',
    );
    // Không đụng tiền.
    const { rows: money } = await pool.query(
      'SELECT 1 FROM payments WHERE booking_id = $1',
      [stay.bookingId],
    );
    expect(money).toEqual([]);
  });

  it('đã xếp phòng: chọn phòng khác cùng hạng hoặc khác hạng đều được', async () => {
    const one = await booked(a, -180, -60);
    await act(a, one.stayId, 'assign', { roomId: a.rooms['102'] }).expect(200);
    await stayed(a.tokens.CHU, one.stayId, a.rooms['202']).expect(200);
    expect((await stayRow(one.stayId)).roomId).toBe(a.rooms['202']);
    const two = await booked(a, -180, -60);
    await stayed(a.tokens.CHU, two.stayId, a.rooms['101']).expect(200);
    expect(await stayedRows()).toHaveLength(2);
    expect((await stayedRows())[0].details).toMatchObject({
      fromRoomId: a.rooms['102'],
      roomId: a.rooms['202'],
    });
  });

  it('bấm lại cùng phòng (mất mạng) thì 200, không ghi thêm; khác phòng thì 409', async () => {
    const stay = await booked(a, -180, -60);
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['102']).expect(200);
    const after = await stayRow(stay.stayId);
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['102']).expect(200);
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['202']).expect(409);
    expect(await stayRow(stay.stayId)).toEqual(after);
    expect(await stayedRows()).toHaveLength(1);
  });

  it('chưa tới giờ ra, đang ở, đã trả phòng thường, không đến, đơn huỷ, đơn đang giữ: 409', async () => {
    const future = await booked(a, -30, 60);
    await stayed(a.tokens.CHU, future.stayId, a.rooms['102']).expect(409);

    const inside = await booked(a, -30, 60);
    await act(a, inside.stayId, 'check-in', { roomId: a.rooms['202'] }).expect(
      200,
    );
    await stayed(a.tokens.CHU, inside.stayId, a.rooms['202']).expect(409);
    await act(a, inside.stayId, 'check-out').expect(200);
    await stayed(a.tokens.CHU, inside.stayId, a.rooms['202']).expect(409);

    const noShow = await booked(a, -180, -60);
    await act(a, noShow.stayId, 'no-show').expect(200);
    await stayed(a.tokens.CHU, noShow.stayId, a.rooms['102']).expect(409);

    const cancelled = await booked(a, -180, -60);
    await post(a.tokens.LT, `/bookings/${cancelled.bookingId}/cancel`, {
      cancelledBy: 'guest',
      confirmEndedPeriod: true,
    }).expect(200);
    await stayed(a.tokens.CHU, cancelled.stayId, a.rooms['102']).expect(409);

    const held = await post(a.tokens.LT, '/bookings', {
      channelCode: 'zalo',
      rooms: [
        {
          roomTypeId: a.types.STANDARD,
          stayType: 'hour',
          startsAt: inMinutes(-180),
          endsAt: inMinutes(-60),
        },
      ],
      confirmEndedPeriod: true,
    }).expect(201);
    const heldStay = await stayOf(
      (held.body as { bookingId: string }).bookingId,
    );
    await stayed(a.tokens.CHU, heldStay, a.rooms['102']).expect(409);

    expect((await stayRow(noShow.stayId)).status).toBe('no_show');
    expect((await stayRow(future.stayId)).status).toBe('reserved');
    expect(await stayedRows()).toEqual([]);
  });

  it('đơn còn chờ "Nhận đơn": đóng dòng chờ, không ghi là người bấm đã nhận (KPI không đổi)', async () => {
    const stay = await booked(a, -180, -60);
    await pool.query(
      `INSERT INTO booking_acks (booking_id, hotel_id, waiting_since, escalate_at)
       VALUES ($1, $2, now() - interval '3 hours', now() - interval '179 minutes')`,
      [stay.bookingId, a.id],
    );
    await stayed(a.tokens.QL, stay.stayId, a.rooms['102']).expect(200);
    const { rows } = await pool.query<{
      status: string;
      acknowledged_by: string | null;
    }>(
      'SELECT status, acknowledged_by FROM booking_acks WHERE booking_id = $1',
      [stay.bookingId],
    );
    expect(rows).toEqual([{ status: 'closed', acknowledged_by: null }]);
    const { rows: acked } = await pool.query(
      `SELECT 1 FROM audit_log WHERE action = 'booking.acknowledged'`,
    );
    expect(acked).toEqual([]);
    expect((await stayedRows())[0].details).toMatchObject({ ackClosed: true });
  });
});

describe('không đặt trùng phòng', () => {
  it('phòng đã có khách khác ở trong khoảng đó: 409, không đổi gì', async () => {
    const stay = await booked(a, -180, -60);
    await pastGuest(a, '102', ago(150), ago(90), ago(150), ago(90));
    const before = await stayRow(stay.stayId);
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['102']).expect(409);
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await stayedRows()).toEqual([]);
  });

  it('khách trước ở quá giờ, trả phòng sau giờ vào của đơn: 409', async () => {
    // Giờ ra hẹn trước giờ vào của đơn (ràng buộc chống trùng cho qua), nhưng khách thật
    // còn trong phòng tới 150 phút trước.
    await pastGuest(a, '102', ago(320), ago(200), ago(320), ago(150));
    const stay = await booked(a, -180, -60);
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['102']).expect(409);
    expect((await stayRow(stay.stayId)).status).toBe('reserved');
  });

  it('khách đang quá giờ chưa trả phòng: 409', async () => {
    await pastGuest(a, '102', ago(320), ago(200), ago(320), null);
    const stay = await booked(a, -180, -60);
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['102']).expect(409);
  });

  it('phòng đang có khách vào sau giờ ra của đơn: vẫn chốt được', async () => {
    const stay = await booked(a, -180, -60);
    const now = await booked(a, -30, 60);
    await act(a, now.stayId, 'check-in', { roomId: a.rooms['102'] }).expect(
      200,
    );
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['102']).expect(200);
    expect((await stayRow(now.stayId)).status).toBe('checked_in');
  });

  it('hai người cùng chốt hai lượt trùng giờ vào cùng một phòng: chỉ một lượt được', async () => {
    const one = await booked(a, -180, -60);
    const two = await booked(a, -170, -70);
    const results = await Promise.all([
      stayed(a.tokens.CHU, one.stayId, a.rooms['102']).then((r) => r.status),
      stayed(a.tokens.QL, two.stayId, a.rooms['102']).then((r) => r.status),
    ]);
    expect(results.sort((x, y) => x - y)).toEqual([200, 409]);
    const { rows } = await pool.query(
      `SELECT 1 FROM booking_rooms WHERE room_id = $1 AND status = 'checked_out'`,
      [a.rooms['102']],
    );
    expect(rows).toHaveLength(1);
  });
});

describe('tồn phòng và giữ chỗ hết hạn', () => {
  // Phút dọn kéo khoảng chiếm phòng qua bây giờ: chốt vào hạng Deluxe (một phòng) làm hạng
  // đó bận thêm ở block đang chạy.
  async function cleaningIntoNow() {
    await pool.query('UPDATE hotels SET cleaning_minutes = 60 WHERE id = $1', [
      a.id,
    ]);
    const stay = await booked(a, -120, -10);
    const held = await post(a.tokens.LT, '/bookings', {
      channelCode: 'zalo',
      rooms: [
        {
          roomTypeId: a.types.DELUXE,
          stayType: 'hour',
          startsAt: inMinutes(0),
          endsAt: inMinutes(60),
        },
      ],
    }).expect(201);
    return { stay, heldId: (held.body as { bookingId: string }).bookingId };
  }

  it('giữ chỗ còn hạn chiếm phòng cuối của hạng: 409 hết phòng, không đổi gì', async () => {
    const { stay, heldId } = await cleaningIntoNow();
    const before = await stayRow(stay.stayId);
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['101']).expect(409);
    expect(await stayRow(stay.stayId)).toEqual(before);
    const { rows } = await pool.query<{ status: string }>(
      'SELECT status FROM bookings WHERE id = $1',
      [heldId],
    );
    expect(rows[0].status).toBe('held');
  });

  it('giữ chỗ đã quá 10 phút được nhả trước: chốt được', async () => {
    const { stay, heldId } = await cleaningIntoNow();
    await pool.query(
      `UPDATE bookings SET hold_expires_at = now() - interval '1 minute' WHERE id = $1`,
      [heldId],
    );
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['101']).expect(200);
    const { rows } = await pool.query<{ status: string }>(
      'SELECT status FROM bookings WHERE id = $1',
      [heldId],
    );
    expect(rows[0].status).toBe('expired');
  });

  it('đơn nhiều phòng: chốt một lượt, lượt kia vẫn giữ phòng', async () => {
    const held = await post(a.tokens.LT, '/bookings', {
      channelCode: 'zalo',
      rooms: [0, 1].map(() => ({
        roomTypeId: a.types.STANDARD,
        stayType: 'hour',
        startsAt: inMinutes(-180),
        endsAt: inMinutes(-60),
      })),
      confirmEndedPeriod: true,
    }).expect(201);
    const bookingId = (held.body as { bookingId: string }).bookingId;
    await post(a.tokens.LT, `/bookings/${bookingId}/confirm`).expect(200);
    const { rows } = await pool.query<{ id: string }>(
      'SELECT id FROM booking_rooms WHERE booking_id = $1 ORDER BY id',
      [bookingId],
    );
    await stayed(a.tokens.CHU, rows[0].id, a.rooms['102']).expect(200);
    expect((await stayRow(rows[1].id)).status).toBe('reserved');
    expect((await settlement(bookingId)).state).toBe('open');
    await stayed(a.tokens.CHU, rows[1].id, a.rooms['202']).expect(200);
    // Zalo không khai điều khoản: không có công nợ, nhưng đơn đã kết thúc.
    expect((await settlement(bookingId)).state).not.toBe('open');
  });
});

describe('kỳ đối soát theo giờ ra hẹn', () => {
  it('đơn G2J 300.000đ chưa thu: vào kỳ của giờ ra, kênh nợ 255.000đ; báo cáo ngày theo giờ hẹn', async () => {
    const stay = await insertBooking(
      a,
      at('2026-11-10T09:00:00'),
      at('2026-11-10T11:00:00'),
    );
    expect((await settlement(stay.bookingId)).state).toBe('open');
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['102']).expect(200);
    expect(await settlement(stay.bookingId)).toEqual({
      state: 'counted',
      settleOn: '2026-11-10',
      channelNetVnd: '255000',
    });
    const report = await request(app.getHttpServer())
      .get('/reports/daily')
      .query({ date: '2026-11-10' })
      .set('Authorization', `Bearer ${a.tokens.CHU}`)
      .expect(200);
    expect(report.body).toMatchObject({
      stays: { checkedIn: 1, checkedOut: 1 },
    });
    const g2j = await request(app.getHttpServer())
      .get('/settlements/g2j')
      .query({ month: '2026-11', half: '1' })
      .set('Authorization', `Bearer ${a.tokens.CHU}`)
      .expect(200);
    expect(JSON.stringify(g2j.body)).toContain(stay.bookingId);
  });

  it('kỳ đã qua: hỏi xác nhận (409), xác nhận thì ghi và nhật ký có kỳ', async () => {
    const stay = await insertBooking(
      a,
      at('2026-11-10T09:00:00'),
      at('2026-11-10T11:00:00'),
    );
    const warned = await stayed(a.tokens.CHU, stay.stayId, a.rooms['102'], {
      confirmEndedPeriod: undefined,
    }).expect(409);
    expect(warned.body).toMatchObject({ errorCode: 'settlement_period_ended' });
    expect((await stayRow(stay.stayId)).status).toBe('reserved');
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['102']).expect(200);
    expect((await stayedRows())[0].details).toMatchObject({
      endedPeriodFrom: '2026-11-01',
      endedPeriodTo: '2026-11-15',
    });
  });

  it('kỳ đã khoá: chặn (409), kể cả đã xác nhận; không đổi gì', async () => {
    const stay = await insertBooking(
      a,
      at('2026-11-10T09:00:00'),
      at('2026-11-10T11:00:00'),
    );
    await pool.query(
      `INSERT INTO settlement_locks (hotel_id, channel_code, period_from, period_to, locked_by)
       VALUES ($1, 'g2j', '2026-11-01', '2026-11-15', $2)`,
      [a.id, a.staff.CHU],
    );
    const before = await stayRow(stay.stayId);
    const response = await stayed(
      a.tokens.CHU,
      stay.stayId,
      a.rooms['102'],
    ).expect(409);
    expect(response.body).toMatchObject({
      errorCode: 'settlement_period_locked',
    });
    expect(await stayRow(stay.stayId)).toEqual(before);
    expect(await stayedRows()).toEqual([]);
    expect(await outboxTypes(stay.bookingId)).not.toContain(
      'booking.checked_out',
    );
  });

  it('khoá kỳ khác (kỳ sau) không chặn', async () => {
    const stay = await insertBooking(
      a,
      at('2026-11-10T09:00:00'),
      at('2026-11-10T11:00:00'),
    );
    await pool.query(
      `INSERT INTO settlement_locks (hotel_id, channel_code, period_from, period_to, locked_by)
       VALUES ($1, 'g2j', '2026-11-16', '2026-11-30', $2)`,
      [a.id, a.staff.CHU],
    );
    await stayed(a.tokens.CHU, stay.stayId, a.rooms['102']).expect(200);
  });
});

describe('database chặn đường tắt reserved -> checked_out', () => {
  const direct = (stayId: string, checkedIn: string, checkedOut: string) =>
    pool.query(
      `UPDATE booking_rooms SET status = 'checked_out', room_id = $2,
         checked_in_at = ${checkedIn}, checked_out_at = ${checkedOut}
       WHERE id = $1`,
      [stayId, a.rooms['102']],
    );

  it('giờ ra chưa qua, hoặc giờ vào/ra khác giờ hẹn: bị từ chối', async () => {
    const future = await booked(a, -30, 60);
    await expect(
      direct(future.stayId, 'starts_at', 'ends_at'),
    ).rejects.toMatchObject({ constraint: 'booking_rooms_status_transition' });
    const past = await booked(a, -180, -60);
    await expect(
      direct(past.stayId, "starts_at + interval '5 minutes'", 'ends_at'),
    ).rejects.toMatchObject({ constraint: 'booking_rooms_status_transition' });
    await expect(
      direct(past.stayId, 'starts_at', "ends_at - interval '5 minutes'"),
    ).rejects.toMatchObject({ constraint: 'booking_rooms_status_transition' });
    await expect(
      pool.query(
        `UPDATE booking_rooms SET status = 'checked_out', room_id = $2,
           starts_at = starts_at - interval '1 hour',
           checked_in_at = starts_at - interval '1 hour', checked_out_at = ends_at
         WHERE id = $1`,
        [past.stayId, a.rooms['102']],
      ),
    ).rejects.toMatchObject({ constraint: 'booking_rooms_status_transition' });
    // Không đến rồi mới "đã ở xong" thì không cho (ngoài phạm vi câu 98).
    await act(a, past.stayId, 'no-show').expect(200);
    await expect(
      direct(past.stayId, 'starts_at', 'ends_at'),
    ).rejects.toMatchObject({ constraint: 'booking_rooms_status_transition' });
  });
});
