import { randomUUID } from 'node:crypto';
import { INestApplication } from '@nestjs/common';
import { PasswordHasher } from '@nestjs/authentication';
import { Test } from '@nestjs/testing';
import { ThrottlerGuard } from '@nestjs/throttler';
import pg from 'pg';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { StaffRole } from '../src/staff/staff.types.js';
import { createTestDatabase, TestDatabase } from './support/test-database.js';

const PASSWORD = 'mat-khau-dung-1';

let database: TestDatabase;
let pool: pg.Pool;
let app: INestApplication<App>;
let hotelA: string;
let hotelB: string;
let typeId: string;
const staffIds: Partial<Record<string, string>> = {};
const tokens: Partial<Record<string, string>> = {};

const http = () => request(app.getHttpServer());
const auth = (who: string) => ({ Authorization: `Bearer ${tokens[who]}` });
const pay = (who: string, id: string, body: object) =>
  http().post(`/bookings/${id}/payments`).set(auth(who)).send(body);
const correct = (who: string, id: string, body: object) =>
  http().post(`/bookings/${id}/payments/corrections`).set(auth(who)).send(body);
const queue = (who: string, status?: string) =>
  http()
    .get('/payment-reviews')
    .query(status ? { status } : {})
    .set(auth(who));
const approve = (who: string, body: object) =>
  http().post('/payment-reviews').set(auth(who)).send(body);

interface QueueItem {
  paymentId: string;
  bookingId: string;
  status: string;
  expectedVnd: number;
  outcome: string | null;
  receivedVnd: number | null;
  reviewedAt: string | null;
}

const reviewOf = async (paymentId: string) =>
  (
    await pool.query<{ status: string; outcome: string | null }>(
      'SELECT status, outcome FROM payment_reviews WHERE payment_id = $1',
      [paymentId],
    )
  ).rows[0];
const logOf = async (paymentId: string) =>
  (
    await pool.query<{ request_id: string; previous_status: string }>(
      'SELECT request_id, previous_status FROM payment_review_log WHERE payment_id = $1 ORDER BY id',
      [paymentId],
    )
  ).rows;
const auditOf = async (bookingId: string) =>
  (
    await pool.query<{ action: string; details: Record<string, unknown> }>(
      `SELECT action, details FROM audit_log
       WHERE target_id = $1 AND action LIKE 'payment.%' ORDER BY id`,
      [bookingId],
    )
  ).rows;

async function booking(hotelId = hotelA) {
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO bookings (hotel_id, channel_code, status) VALUES ($1, 'zalo', 'confirmed')
     RETURNING id`,
    [hotelId],
  );
  return rows[0].id;
}

let stayDay = 0;

/** Booking có một lượt ở đã check-in (mỗi booking một phòng riêng để không trùng giờ). */
async function checkedInBooking() {
  const id = await booking();
  const { rows: rooms } = await pool.query<{ id: string }>(
    `INSERT INTO rooms (hotel_id, room_type_id, code) VALUES ($1, $2, $3) RETURNING id`,
    [hotelA, typeId, `P${randomUUID().slice(0, 8).toUpperCase()}`],
  );
  // Mỗi lần một ngày khác: tồn phòng tính theo hạng phòng, không theo phòng.
  stayDay += 1;
  const from = new Date(`2026-11-${10 + stayDay}T19:00:00+07:00`);
  const to = new Date(`2026-11-${10 + stayDay}T21:00:00+07:00`);
  const { rows: stays } = await pool.query<{ id: string }>(
    `INSERT INTO booking_rooms
       (hotel_id, booking_id, room_type_id, room_id, stay_type, starts_at, ends_at)
     VALUES ($1, $2, $3, $4, 'hour', $5, $6) RETURNING id`,
    [hotelA, id, typeId, rooms[0].id, from, to],
  );
  await pool.query(
    `UPDATE booking_rooms SET status = 'checked_in', checked_in_at = $2 WHERE id = $1`,
    [stays[0].id, from],
  );
  return id;
}

async function banking(bookingId: string, amountVnd = 500_000, who = 'LT') {
  const { body } = await pay(who, bookingId, {
    requestId: randomUUID(),
    kind: 'booking',
    method: 'banking',
    amountVnd,
  }).expect(201);
  return (body as { id: string }).id;
}

beforeAll(async () => {
  database = await createTestDatabase();
  pool = database.pool;
  process.env.DATABASE_URL = database.url;
  const hasher = new PasswordHasher({ logN: 10 });
  const passwordHash = await hasher.hash(PASSWORD);
  const { rows } = await pool.query<{ id: string }>(
    `INSERT INTO hotels (name, code) VALUES ('A', 'KSA'), ('B', 'KSB') RETURNING id`,
  );
  [hotelA, hotelB] = rows.map((r) => r.id);
  const types = await pool.query<{ id: string }>(
    `INSERT INTO room_types (hotel_id, code, name) VALUES ($1, 'STANDARD', 'Standard')
     RETURNING id`,
    [hotelA],
  );
  typeId = types.rows[0].id;

  const { AppModule } = await import('../src/app.module.js');
  app = (
    await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(PasswordHasher)
      .useValue(hasher)
      .overrideGuard(ThrottlerGuard)
      .useValue({ canActivate: () => true })
      .compile()
  ).createNestApplication<INestApplication<App>>();
  await app.init();

  const staff: [string, string, string, StaffRole][] = [
    ['CHU', hotelA, 'KSA', 'owner'],
    ['QL', hotelA, 'KSA', 'manager'],
    ['QL2', hotelA, 'KSA', 'manager'],
    ['LT', hotelA, 'KSA', 'receptionist'],
    ['KT', hotelA, 'KSA', 'accountant'],
    ['CHUB', hotelB, 'KSB', 'owner'],
  ];
  for (const [code, hotelId, hotelCode, role] of staff) {
    const { rows: created } = await pool.query<{ id: string }>(
      `INSERT INTO staff (hotel_id, code, display_name, role, password_hash, must_change_password)
       VALUES ($1, $2, $2, $3, $4, false) RETURNING id`,
      [hotelId, code, role, passwordHash],
    );
    staffIds[code] = created[0].id;
    const response = await http()
      .post('/auth/login')
      .send({ hotelCode, staffCode: code, password: PASSWORD })
      .expect(200);
    tokens[code] = (response.body as { token: string }).token;
  }
  // QL được Chủ cấp quyền duyệt chuyển khoản; QL2 thì không.
  await pool.query(
    `INSERT INTO staff_permissions (staff_id, hotel_id, permission, granted_by)
     VALUES ($1, $2, 'approve_payments', $3)`,
    [staffIds.QL, hotelA, staffIds.CHU],
  );
}, 60_000);

afterAll(async () => {
  await app?.close();
  await database?.drop();
});

describe('Vào hàng chờ', () => {
  it('chuyển khoản trước check-in chờ duyệt; sau check-in vào thẳng đối soát; tiền mặt không vào', async () => {
    const before = await booking();
    const pending = await banking(before);
    await pay('LT', before, {
      requestId: randomUUID(),
      kind: 'booking',
      method: 'cash',
      amountVnd: 10_000,
    }).expect(201);
    const after = await checkedInBooking();
    const direct = await banking(after);

    expect(await reviewOf(pending)).toEqual({
      status: 'pending',
      outcome: null,
    });
    expect(await reviewOf(direct)).toEqual({
      status: 'reconciled_direct',
      outcome: null,
    });
    const { rows } = await pool.query(
      'SELECT count(*)::int AS n FROM payment_reviews WHERE booking_id = $1',
      [before],
    );
    expect(rows[0].n).toBe(1);

    const { body } = await queue('CHU').expect(200);
    const ids = (body as QueueItem[]).map((i) => i.paymentId);
    expect(ids).toContain(pending);
    expect(ids).not.toContain(direct);
    expect((await auditOf(before))[0].details).toMatchObject({
      paymentId: pending,
      reviewStatus: 'pending',
    });
  });
});

describe('Duyệt', () => {
  it('duyệt hàng loạt: khớp và lệch tiền, nhật ký chỉ thêm, bấm lại không ghi trùng', async () => {
    const b1 = await booking();
    const b2 = await booking();
    const p1 = await banking(b1, 300_000);
    const p2 = await banking(b2, 200_000);
    const body = {
      requestId: randomUUID(),
      items: [
        { paymentId: p1, receivedVnd: 300_000, outcome: 'matched' },
        {
          paymentId: p2,
          receivedVnd: 150_000,
          outcome: 'mismatched',
          note: 'thiếu 50k',
        },
      ],
    };
    const first = await approve('CHU', body).expect(201);
    expect(first.body.items).toMatchObject([
      {
        paymentId: p1,
        bookingId: b1,
        outcome: 'matched',
        expectedVnd: 300_000,
      },
      {
        paymentId: p2,
        bookingId: b2,
        outcome: 'mismatched',
        receivedVnd: 150_000,
      },
    ]);
    const again = await approve('CHU', body).expect(201);
    expect(again.body).toEqual(first.body);
    // Cùng mã, khác nội dung: 409.
    await approve('CHU', {
      ...body,
      items: [body.items[0]],
    })
      .expect(409)
      .expect(({ body: b }) => expect(b.errorCode).toBe('request_id_reused'));

    expect(await reviewOf(p1)).toEqual({
      status: 'reviewed',
      outcome: 'matched',
    });
    expect(await logOf(p1)).toHaveLength(1);
    expect((await auditOf(b2)).map((a) => a.action)).toEqual([
      'payment.recorded',
      'payment.reviewed',
    ]);
    expect((await auditOf(b2))[1].details).toEqual({
      paymentId: p2,
      requestId: body.requestId,
      outcome: 'mismatched',
      expectedVnd: 200_000,
      receivedVnd: 150_000,
      previousStatus: 'pending',
    });
    // Ghi chú không vào audit_log.
    expect(JSON.stringify(await auditOf(b2))).not.toContain('thiếu');

    const pendingIds = ((await queue('CHU')).body as QueueItem[]).map(
      (i) => i.paymentId,
    );
    expect(pendingIds).not.toContain(p1);
    const reviewed = (await queue('CHU', 'reviewed')).body as QueueItem[];
    expect(reviewed.find((i) => i.paymentId === p2)).toMatchObject({
      outcome: 'mismatched',
      receivedVnd: 150_000,
    });

    await expect(
      pool.query('DELETE FROM payment_review_log WHERE payment_id = $1', [p1]),
    ).rejects.toThrow();
  });

  it('cùng mã gửi đồng thời chỉ ghi một lần', async () => {
    const id = await booking();
    const p = await banking(id, 100_000);
    const body = {
      requestId: randomUUID(),
      items: [{ paymentId: p, receivedVnd: 100_000, outcome: 'matched' }],
    };
    const responses = await Promise.all(
      Array.from({ length: 4 }, () => approve('CHU', body)),
    );
    expect(responses.map((r) => r.status)).toEqual([201, 201, 201, 201]);
    expect(await logOf(p)).toHaveLength(1);
  });

  it('người khác gửi lại đúng mã và nội dung: 409, không nhận kết quả của người đã duyệt', async () => {
    const p = await banking(await booking(), 100_000);
    const body = {
      requestId: randomUUID(),
      items: [{ paymentId: p, receivedVnd: 100_000, outcome: 'matched' }],
    };
    await approve('CHU', body).expect(201);
    const other = await approve('QL', body).expect(409);
    expect(other.body).toMatchObject({ errorCode: 'request_id_reused' });
    expect(await logOf(p)).toHaveLength(1);
  });

  it('kết quả phải khớp thực nhận; một khoản sai thì cả lượt không ghi', async () => {
    const id = await booking();
    const ok = await banking(id, 100_000);
    const bad = await banking(id, 200_000);
    await approve('CHU', {
      requestId: randomUUID(),
      items: [
        { paymentId: ok, receivedVnd: 100_000, outcome: 'matched' },
        { paymentId: bad, receivedVnd: 150_000, outcome: 'matched' },
      ],
    })
      .expect(400)
      .expect(({ body }) => expect(body.errorCode).toBe('outcome_mismatch'));
    expect(await reviewOf(ok)).toMatchObject({ status: 'pending' });
    expect(await logOf(ok)).toHaveLength(0);

    // Chưa thấy tiền rồi tiền về: duyệt lại được.
    await approve('CHU', {
      requestId: randomUUID(),
      items: [{ paymentId: bad, receivedVnd: 0, outcome: 'not_received' }],
    }).expect(201);
    await approve('CHU', {
      requestId: randomUUID(),
      items: [{ paymentId: bad, receivedVnd: 200_000, outcome: 'matched' }],
    }).expect(201);
    expect((await logOf(bad)).map((l) => l.previous_status)).toEqual([
      'pending',
      'reviewed',
    ]);

    // Huỷ booking: quyết định của người duyệt, nhận mọi số.
    await approve('CHU', {
      requestId: randomUUID(),
      items: [{ paymentId: ok, receivedVnd: 0, outcome: 'cancelled' }],
    }).expect(201);

    // Trùng khoản trong một lượt: 400.
    await approve('CHU', {
      requestId: randomUUID(),
      items: [
        { paymentId: ok, receivedVnd: 0, outcome: 'cancelled' },
        { paymentId: ok, receivedVnd: 0, outcome: 'cancelled' },
      ],
    }).expect(400);
  });

  it('khoản vào thẳng đối soát, tiền mặt, khoản không tồn tại thì không duyệt', async () => {
    const after = await checkedInBooking();
    const direct = await banking(after);
    await approve('CHU', {
      requestId: randomUUID(),
      items: [{ paymentId: direct, receivedVnd: 500_000, outcome: 'matched' }],
    })
      .expect(409)
      .expect(({ body }) =>
        expect(body.errorCode).toBe('payment_not_reviewable'),
      );
    const id = await booking();
    const { body: cash } = await pay('LT', id, {
      requestId: randomUUID(),
      kind: 'booking',
      method: 'cash',
      amountVnd: 1_000,
    }).expect(201);
    await approve('CHU', {
      requestId: randomUUID(),
      items: [{ paymentId: cash.id, receivedVnd: 1_000, outcome: 'matched' }],
    }).expect(404);
    await approve('CHU', {
      requestId: randomUUID(),
      items: [{ paymentId: randomUUID(), receivedVnd: 1, outcome: 'matched' }],
    }).expect(404);
  });
});

describe('Hai người duyệt cùng khoản', () => {
  const find = async (paymentId: string, status?: string) =>
    ((await queue('CHU', status)).body as QueueItem[]).find(
      (i) => i.paymentId === paymentId,
    )!;

  it('màn hình cũ không ghi đè: 409 cả lượt, xem lại rồi duyệt được', async () => {
    const id = await booking();
    const p = await banking(id, 100_000);
    const other = await banking(id, 50_000);
    const seen = await find(p);
    expect(seen.reviewedAt).toBeNull();
    const item = (receivedVnd: number, from: QueueItem) => ({
      paymentId: p,
      receivedVnd,
      outcome: receivedVnd === 100_000 ? 'matched' : 'mismatched',
      expectedReviewedAt: from.reviewedAt,
      expectedVnd: from.expectedVnd,
    });
    const first = { requestId: randomUUID(), items: [item(100_000, seen)] };
    await approve('CHU', first).expect(201);
    await approve('QL', {
      requestId: randomUUID(),
      items: [
        { paymentId: other, receivedVnd: 50_000, outcome: 'matched' },
        item(90_000, seen),
      ],
    })
      .expect(409)
      .expect(({ body }) =>
        expect(body).toMatchObject({
          errorCode: 'review_changed',
          paymentId: p,
        }),
      );
    expect(await reviewOf(p)).toMatchObject({ outcome: 'matched' });
    expect(await reviewOf(other)).toMatchObject({ status: 'pending' });
    // Mất phản hồi rồi gửi lại đúng lượt đã ghi: vẫn thành công.
    await approve('CHU', first).expect(201);
    expect(await logOf(p)).toHaveLength(1);

    // Giờ đọc từ API chỉ tới mili giây, database giữ tới micro giây.
    await approve('QL', {
      requestId: randomUUID(),
      items: [item(90_000, await find(p, 'reviewed'))],
    }).expect(201);
    expect(await reviewOf(p)).toMatchObject({ outcome: 'mismatched' });
  });

  it('gửi đồng thời với cùng số đã thấy: chỉ một người ghi được', async () => {
    const p = await banking(await booking(), 100_000);
    const send = (who: string) =>
      approve(who, {
        requestId: randomUUID(),
        items: [
          {
            paymentId: p,
            receivedVnd: 100_000,
            outcome: 'matched',
            expectedReviewedAt: null,
            expectedVnd: 100_000,
          },
        ],
      });
    const statuses = (await Promise.all([send('CHU'), send('QL')])).map(
      (r) => r.status,
    );
    expect(statuses.sort((a, b) => a - b)).toEqual([201, 409]);
    expect(await logOf(p)).toHaveLength(1);
  });

  it('số phải nhận đã đổi thì 409', async () => {
    const id = await booking();
    const p = await banking(id, 100_000);
    await correct('LT', id, {
      requestId: randomUUID(),
      correctsId: p,
      method: 'banking',
      amountVnd: 30_000,
    }).expect(201);
    await approve('CHU', {
      requestId: randomUUID(),
      items: [
        {
          paymentId: p,
          receivedVnd: 100_000,
          outcome: 'matched',
          expectedReviewedAt: null,
          expectedVnd: 100_000,
        },
      ],
    })
      .expect(409)
      .expect(({ body }) => expect(body.errorCode).toBe('review_changed'));
  });
});

describe('Danh sách dài', () => {
  it('Đã duyệt: mới duyệt nằm đầu dù ghi từ lâu; cắt ở 500 thì báo; hàng chờ giữ cũ trước', async () => {
    const id = await booking();
    const old = await banking(id, 1_000);
    const next = await banking(id, 2_000);
    // 501 khoản đã duyệt từ hôm qua, vào danh sách trước khoản `old`.
    const { rows } = await pool.query<{ id: string }>(
      `INSERT INTO payments (hotel_id, booking_id, kind, method, amount_vnd, request_id)
       SELECT $1, $2, 'booking', 'banking', 1000, gen_random_uuid()
       FROM generate_series(1, 501) RETURNING id`,
      [hotelA, id],
    );
    await pool.query(
      `INSERT INTO payment_reviews (payment_id, hotel_id, booking_id, status, outcome,
         received_vnd, expected_vnd, reviewed_by, reviewed_at, created_at)
       SELECT p, $2, $3, 'reviewed', 'matched', 1000, 1000, $4,
         now() - interval '1 day', now() - interval '2 days'
       FROM unnest($1::uuid[]) p`,
      [rows.map((r) => r.id), hotelA, id, staffIds.CHU],
    );
    const open = await queue('CHU').expect(200);
    expect(open.headers['x-truncated']).toBeUndefined();
    const openIds = (open.body as QueueItem[]).map((i) => i.paymentId);
    expect(openIds).toContain(old);
    expect(openIds.indexOf(old)).toBeLessThan(openIds.indexOf(next));

    await approve('CHU', {
      requestId: randomUUID(),
      items: [{ paymentId: old, receivedVnd: 1_000, outcome: 'matched' }],
    }).expect(201);
    const reviewed = await queue('CHU', 'reviewed').expect(200);
    const items = reviewed.body as QueueItem[];
    expect(items).toHaveLength(500);
    expect(items[0].paymentId).toBe(old);
    expect(reviewed.headers['x-truncated']).toBe('true');
  });
});

describe('Sửa tiền sau khi duyệt', () => {
  it('sửa bớt bằng chuyển khoản: chờ duyệt lại với số mới; sửa bằng tiền mặt thì không', async () => {
    const id = await booking();
    const p = await banking(id, 500_000);
    await approve('CHU', {
      requestId: randomUUID(),
      items: [{ paymentId: p, receivedVnd: 500_000, outcome: 'matched' }],
    }).expect(201);

    // Hoàn tiền mặt cho khách: tiền về tài khoản không đổi.
    await correct('LT', id, {
      requestId: randomUUID(),
      correctsId: p,
      method: 'cash',
      amountVnd: 20_000,
    }).expect(201);
    expect(await reviewOf(p)).toMatchObject({ status: 'reviewed' });

    const { body: fix } = await correct('LT', id, {
      requestId: randomUUID(),
      correctsId: p,
      method: 'banking',
      amountVnd: 50_000,
    }).expect(201);
    expect(await reviewOf(p)).toEqual({
      status: 're_review',
      outcome: 'matched',
    });
    const audit = await auditOf(id);
    expect(audit.at(-1)).toEqual({
      action: 'payment.review_reopened',
      details: { paymentId: p, correctionId: fix.id, amountVnd: -50_000 },
    });

    const item = ((await queue('CHU')).body as QueueItem[]).find(
      (i) => i.paymentId === p,
    );
    expect(item).toMatchObject({
      status: 're_review',
      expectedVnd: 450_000,
      outcome: 'matched',
      receivedVnd: 500_000,
    });
    // Số cũ không còn khớp.
    await approve('CHU', {
      requestId: randomUUID(),
      items: [{ paymentId: p, receivedVnd: 500_000, outcome: 'matched' }],
    }).expect(400);
    await approve('CHU', {
      requestId: randomUUID(),
      items: [{ paymentId: p, receivedVnd: 450_000, outcome: 'matched' }],
    }).expect(201);
    expect((await logOf(p)).map((l) => l.previous_status)).toEqual([
      'pending',
      're_review',
    ]);
  });
});

describe('Quyền và khách sạn', () => {
  it('Chủ và người được cấp duyệt; Quản lý chưa cấp, Lễ tân, Kế toán 403', async () => {
    const id = await booking();
    const p = await banking(id, 10_000);
    const body = () => ({
      requestId: randomUUID(),
      items: [{ paymentId: p, receivedVnd: 10_000, outcome: 'matched' }],
    });
    for (const who of ['QL2', 'LT', 'KT']) {
      await queue(who).expect(403);
      await approve(who, body()).expect(403);
    }
    await queue('QL').expect(200);
    await approve('QL', body()).expect(201);
    await http().get('/payment-reviews').expect(401);
  });

  it('thu quyền có hiệu lực ngay', async () => {
    const id = await booking();
    const p = await banking(id, 10_000);
    await pool.query(
      `INSERT INTO staff_permissions (staff_id, hotel_id, permission) VALUES ($1, $2, 'approve_payments')`,
      [staffIds.QL2, hotelA],
    );
    await queue('QL2').expect(200);
    await pool.query('DELETE FROM staff_permissions WHERE staff_id = $1', [
      staffIds.QL2,
    ]);
    await approve('QL2', {
      requestId: randomUUID(),
      items: [{ paymentId: p, receivedVnd: 10_000, outcome: 'matched' }],
    }).expect(403);
  });

  it('khách sạn khác không thấy, không duyệt được', async () => {
    const id = await booking();
    const p = await banking(id, 10_000);
    const items = ((await queue('CHUB')).body as QueueItem[]).map(
      (i) => i.paymentId,
    );
    expect(items).toHaveLength(0);
    await approve('CHUB', {
      requestId: randomUUID(),
      items: [{ paymentId: p, receivedVnd: 10_000, outcome: 'matched' }],
    }).expect(404);
    expect(await reviewOf(p)).toMatchObject({ status: 'pending' });
  });

  it('dữ liệu sai thì 400', async () => {
    await approve('CHU', { requestId: 'x', items: [] }).expect(400);
    await approve('CHU', {
      requestId: randomUUID(),
      items: [{ paymentId: randomUUID(), receivedVnd: -1, outcome: 'matched' }],
    }).expect(400);
    await queue('CHU', 'khac').expect(400);
  });
});
