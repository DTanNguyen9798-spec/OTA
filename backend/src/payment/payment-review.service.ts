import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
  UnauthorizedException,
} from '@nestjs/common';
import pg from 'pg';
import { AuditService } from '../audit/audit.service.js';
import { DatabaseService } from '../database/database.service.js';
import { StaffPolicy } from '../staff/staff.policy.js';
import type {
  StaffPermission,
  StaffRole,
  StaffUser,
} from '../staff/staff.types.js';
import type { PaymentRow } from './payment.js';
import {
  type ApprovePayments,
  canReview,
  initialReviewStatus,
  outcomeAgrees,
  type ReviewQueueItem,
  type ReviewQueueQuery,
  type ReviewResult,
  type ReviewStatus,
  statusAfterAmountChange,
} from './payment-review.js';

const requestReused = () =>
  new ConflictException({
    statusCode: 409,
    message: 'Mã yêu cầu đã dùng cho một lần duyệt khác',
    errorCode: 'request_id_reused',
  });

/** Số phải nhận: khoản gốc + các dòng sửa bớt bằng chuyển khoản (số âm). */
const EXPECTED = `(p.amount_vnd + COALESCE((
    SELECT sum(c.amount_vnd) FROM payments c
    WHERE c.corrects_id = p.id AND c.method = 'banking'), 0))::float8`;

interface LockedReview {
  paymentId: string;
  bookingId: string;
  status: ReviewStatus;
  expectedVnd: number;
}

/**
 * Hàng chờ duyệt chuyển khoản (docs/nghiep-vu-khach-san.md, mục 3). Quyền
 * `approve_payments` đọc lại trong transaction; thứ tự khoá: nhân viên, bookings (theo id),
 * rồi dòng duyệt. Ghi tiền (PaymentService) khoá booking trước rồi mới gọi các hàm `on...`.
 */
@Injectable()
export class PaymentReviewService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  private readonly policy = new StaffPolicy();

  queue(actor: StaffUser, query: ReviewQueueQuery): Promise<ReviewQueueItem[]> {
    const statuses = query.status ? [query.status] : ['pending', 're_review'];
    return this.db.query<ReviewQueueItem>(
      `SELECT r.payment_id AS "paymentId", r.booking_id AS "bookingId",
         b.code AS "bookingCode", b.channel_code AS "channelCode",
         b.external_code AS "externalCode", p.kind, r.status,
         p.amount_vnd::float8 AS "amountVnd", ${EXPECTED} AS "expectedVnd",
         p.created_at AS "recordedAt", r.outcome,
         r.received_vnd::float8 AS "receivedVnd", r.reviewed_at AS "reviewedAt"
       FROM payment_reviews r
       JOIN payments p ON p.id = r.payment_id AND p.hotel_id = r.hotel_id
       JOIN bookings b ON b.id = r.booking_id AND b.hotel_id = r.hotel_id
       WHERE r.hotel_id = $1 AND r.status = ANY($2::text[])
       ORDER BY r.created_at, r.payment_id
       LIMIT 500`,
      [actor.hotelId, statuses],
    );
  }

  /** Duyệt hàng loạt, tất cả hoặc không gì cả. Gửi lại cùng `requestId` trả kết quả cũ. */
  approve(
    actor: StaffUser,
    input: ApprovePayments,
  ): Promise<{ requestId: string; items: ReviewResult[] }> {
    const ids = input.items.map((i) => i.paymentId);
    if (new Set(ids).size !== ids.length) {
      throw new BadRequestException(
        'Một khoản chỉ được duyệt một lần mỗi lượt',
      );
    }
    return this.db.transaction(async (tx) => {
      const current = await this.lockActor(tx, actor);
      if (!this.policy.approvePayments(current)) {
        throw new ForbiddenException('Không có quyền duyệt chuyển khoản');
      }
      // Hai lần gửi cùng mã cùng lúc: lần sau chờ lần trước xong rồi đọc lại.
      await tx.query(
        `SELECT pg_advisory_xact_lock(hashtextextended('payment_review:' || $1 || ':' || $2, 0))`,
        [actor.hotelId, input.requestId],
      );
      const replay = await this.replay(tx, actor, input);
      if (replay) return { requestId: input.requestId, items: replay };

      const locked = await this.lockReviews(tx, actor, ids);
      const results: ReviewResult[] = [];
      for (const item of input.items) {
        const review = locked.get(item.paymentId);
        if (!review) {
          throw new NotFoundException(
            'Không tìm thấy khoản chuyển khoản cần duyệt',
          );
        }
        if (!canReview(review.status)) {
          throw new ConflictException({
            statusCode: 409,
            message:
              'Khoản này thu sau khi khách đã check-in, đã vào thẳng đối soát, không cần duyệt',
            errorCode: 'payment_not_reviewable',
            paymentId: item.paymentId,
          });
        }
        if (
          !outcomeAgrees(item.outcome, review.expectedVnd, item.receivedVnd)
        ) {
          throw new BadRequestException({
            statusCode: 400,
            message: 'Kết quả không khớp với số thực nhận',
            errorCode: 'outcome_mismatch',
            paymentId: item.paymentId,
          });
        }
        const { rows } = await tx
          .query<{ reviewedAt: Date }>(
            `INSERT INTO payment_review_log
               (hotel_id, payment_id, booking_id, request_id, outcome, received_vnd,
                expected_vnd, previous_status, note, reviewer_id)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
             RETURNING created_at AS "reviewedAt"`,
            [
              actor.hotelId,
              item.paymentId,
              review.bookingId,
              input.requestId,
              item.outcome,
              item.receivedVnd,
              review.expectedVnd,
              review.status,
              item.note || null,
              actor.id,
            ],
          )
          .catch((error: unknown) => {
            if (error instanceof pg.DatabaseError && error.code === '23505') {
              throw requestReused();
            }
            throw error;
          });
        const reviewedAt = rows[0].reviewedAt;
        await tx.query(
          `UPDATE payment_reviews SET status = 'reviewed', outcome = $3,
             received_vnd = $4, expected_vnd = $5, reviewed_by = $6,
             reviewed_at = $7, updated_at = now()
           WHERE payment_id = $1 AND hotel_id = $2`,
          [
            item.paymentId,
            actor.hotelId,
            item.outcome,
            item.receivedVnd,
            review.expectedVnd,
            actor.id,
            reviewedAt,
          ],
        );
        await this.audit.record(tx, {
          hotelId: actor.hotelId,
          actorId: actor.id,
          action: 'payment.reviewed',
          target: { type: 'booking', id: review.bookingId },
          details: {
            paymentId: item.paymentId,
            requestId: input.requestId,
            outcome: item.outcome,
            expectedVnd: review.expectedVnd,
            receivedVnd: item.receivedVnd,
            previousStatus: review.status,
          },
        });
        results.push({
          paymentId: item.paymentId,
          bookingId: review.bookingId,
          outcome: item.outcome,
          receivedVnd: item.receivedVnd,
          expectedVnd: review.expectedVnd,
          reviewedAt,
        });
      }
      return { requestId: input.requestId, items: results };
    });
  }

  /**
   * Gọi trong transaction ghi khoản thu gốc, sau khi đã khoá booking. Chỉ chuyển khoản mới
   * có dòng duyệt; trả trạng thái ban đầu (null với tiền mặt).
   */
  async onRecorded(
    tx: pg.ClientBase,
    hotelId: string,
    bookingId: string,
    row: PaymentRow,
  ): Promise<ReviewStatus | null> {
    if (row.method !== 'banking' || row.amountVnd <= 0) return null;
    const { rows } = await tx.query<{ checkedIn: boolean }>(
      `SELECT EXISTS (SELECT 1 FROM booking_rooms
         WHERE booking_id = $1 AND checked_in_at IS NOT NULL) AS "checkedIn"`,
      [bookingId],
    );
    const status = initialReviewStatus({
      method: row.method,
      checkedInBeforePayment: rows[0].checkedIn,
    });
    if (!status) return null;
    await tx.query(
      `INSERT INTO payment_reviews (payment_id, hotel_id, booking_id, status)
       VALUES ($1, $2, $3, $4)`,
      [row.id, hotelId, bookingId, status],
    );
    return status;
  }

  /**
   * Gọi sau khi ghi dòng sửa bớt/hoàn. Sửa bằng chuyển khoản làm đổi số phải nhận: khoản
   * đã duyệt về `Chờ duyệt lại`. Sửa bằng tiền mặt không đổi số tiền về tài khoản.
   */
  async onCorrected(
    tx: pg.ClientBase,
    actor: StaffUser,
    bookingId: string,
    correction: PaymentRow,
  ): Promise<void> {
    if (correction.method !== 'banking' || !correction.correctsId) return;
    const { rows } = await tx.query<{ status: ReviewStatus }>(
      `SELECT status FROM payment_reviews
       WHERE payment_id = $1 AND hotel_id = $2 FOR UPDATE`,
      [correction.correctsId, actor.hotelId],
    );
    if (!rows[0]) return;
    const next = statusAfterAmountChange(rows[0].status);
    if (next === rows[0].status) return;
    await tx.query(
      `UPDATE payment_reviews SET status = $3, updated_at = now()
       WHERE payment_id = $1 AND hotel_id = $2`,
      [correction.correctsId, actor.hotelId, next],
    );
    await this.audit.record(tx, {
      hotelId: actor.hotelId,
      actorId: actor.id,
      action: 'payment.review_reopened',
      target: { type: 'booking', id: bookingId },
      details: {
        paymentId: correction.correctsId,
        correctionId: correction.id,
        amountVnd: correction.amountVnd,
      },
    });
  }

  /** Mã đã dùng: cùng nội dung thì trả kết quả cũ, khác thì 409. */
  private async replay(
    tx: pg.ClientBase,
    actor: StaffUser,
    input: ApprovePayments,
  ): Promise<ReviewResult[] | undefined> {
    const { rows } = await tx.query<
      ReviewResult & { note: string | null; reviewerId: string }
    >(
      `SELECT payment_id AS "paymentId", booking_id AS "bookingId", outcome,
         received_vnd::float8 AS "receivedVnd", expected_vnd::float8 AS "expectedVnd",
         created_at AS "reviewedAt", note, reviewer_id AS "reviewerId"
       FROM payment_review_log WHERE hotel_id = $1 AND request_id = $2
       ORDER BY id`,
      [actor.hotelId, input.requestId],
    );
    if (rows.length === 0) return undefined;
    const byId = new Map(rows.map((r) => [r.paymentId, r]));
    const same =
      rows.length === input.items.length &&
      input.items.every((i) => {
        const r = byId.get(i.paymentId);
        return (
          r !== undefined &&
          r.reviewerId === actor.id &&
          r.outcome === i.outcome &&
          r.receivedVnd === i.receivedVnd &&
          r.note === (i.note || null)
        );
      });
    if (!same) throw requestReused();
    return input.items.map((i) => {
      const {
        note: _note,
        reviewerId: _reviewer,
        ...result
      } = byId.get(i.paymentId)!;
      return result;
    });
  }

  /** Khoá bookings theo id rồi khoá dòng duyệt; chỉ khoản của khách sạn người duyệt. */
  private async lockReviews(
    tx: pg.ClientBase,
    actor: StaffUser,
    paymentIds: string[],
  ): Promise<Map<string, LockedReview>> {
    await tx.query(
      `SELECT b.id FROM bookings b
       WHERE b.hotel_id = $1 AND b.id IN (
         SELECT booking_id FROM payments WHERE hotel_id = $1 AND id = ANY($2::uuid[]))
       ORDER BY b.id FOR NO KEY UPDATE`,
      [actor.hotelId, paymentIds],
    );
    const { rows } = await tx.query<LockedReview>(
      `SELECT r.payment_id AS "paymentId", r.booking_id AS "bookingId", r.status,
         ${EXPECTED} AS "expectedVnd"
       FROM payment_reviews r
       JOIN payments p ON p.id = r.payment_id AND p.hotel_id = r.hotel_id
       WHERE r.hotel_id = $1 AND r.payment_id = ANY($2::uuid[])
       ORDER BY r.payment_id FOR UPDATE OF r`,
      [actor.hotelId, paymentIds],
    );
    return new Map(rows.map((r) => [r.paymentId, r]));
  }

  /**
   * Đọc lại vai trò và quyền duyệt dưới khoá dòng nhân viên (cùng cách
   * `StaffService.lockActor`): người vừa bị thu quyền không hoàn tất lượt duyệt đang dở.
   */
  private async lockActor(
    tx: pg.ClientBase,
    actor: StaffUser,
  ): Promise<StaffUser> {
    // Khoá ở câu riêng: trong cùng một câu, WHERE được xét trước khi chờ khoá, nên phiên hoặc
    // quyền mất trong lúc chờ vẫn lọt. Câu sau chạy sau khi có khoá nên thấy dữ liệu mới.
    await tx.query(
      'SELECT id FROM staff WHERE id = $1 AND hotel_id = $2 FOR SHARE',
      [actor.id, actor.hotelId],
    );
    const { rows } = await tx.query<{
      role: StaffRole;
      permissions: StaffPermission[];
    }>(
      `SELECT s.role,
         ARRAY(SELECT sp.permission FROM staff_permissions sp
               WHERE sp.staff_id = s.id ORDER BY sp.permission) AS permissions
       FROM staff s JOIN staff_sessions ss ON ss.staff_id = s.id
       WHERE s.id = $1 AND s.hotel_id = $2 AND s.is_active
         AND ss.id = $3 AND ss.revoked_at IS NULL
         AND ss.expires_at > clock_timestamp()`,
      [actor.id, actor.hotelId, actor.sessionId],
    );
    if (!rows[0]) {
      throw new UnauthorizedException('Phiên đăng nhập không hợp lệ');
    }
    return { ...actor, role: rows[0].role, permissions: rows[0].permissions };
  }
}
