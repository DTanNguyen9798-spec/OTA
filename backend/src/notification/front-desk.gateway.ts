import { Logger, OnModuleDestroy } from '@nestjs/common';
import { AuthorizationService } from '@nestjs/authorization';
import {
  OnGatewayConnection,
  OnGatewayInit,
  WebSocketGateway,
} from '@nestjs/websockets';
import { type RawData, WebSocket } from 'ws';
import { z } from 'zod';
import type { OutboxEvent } from '../outbox/outbox.worker.js';
import { SessionService } from '../staff/session.service.js';
import { StaffPolicy } from '../staff/staff.policy.js';

export const AUTH_TIMEOUT_MS = 5_000;
export const HEARTBEAT_MS = 25_000;

/** App gặp mã này thì về màn đăng nhập, không tự nối lại. */
export const CLOSE_UNAUTHENTICATED = 4401;
/** Vai trò không nhận đơn, hoặc chưa đổi mật khẩu tạm. */
export const CLOSE_FORBIDDEN = 4403;

const authSchema = z.object({
  event: z.literal('auth'),
  data: z.object({ token: z.string().min(1).max(200) }),
});

interface Desk {
  hotelId: string;
  sessionId: string;
  /** Chưa trả lời ping lần trước thì coi như đã rớt mạng. */
  alive: boolean;
}

/**
 * Kênh báo đơn cho quầy lễ tân. Giao thức: docs/nghiep-vu-khach-san.md, mục 8.
 * Đây chỉ là tiếng gõ cửa: không ai đang nối thì tin mất, app phải tải lại danh sách
 * booking sau mỗi lần nhận `ready`.
 * Danh sách kết nối nằm trong bộ nhớ nên chỉ đúng khi backend chạy MỘT tiến trình.
 */
// Trước khi đăng nhập ai cũng gửi được, nên chỉ nhận tin rất nhỏ.
@WebSocketGateway({ path: '/front-desk', maxPayload: 1024 })
export class FrontDeskGateway
  implements OnGatewayInit, OnGatewayConnection<WebSocket>, OnModuleDestroy
{
  private readonly logger = new Logger(FrontDeskGateway.name);
  private readonly desks = new Map<WebSocket, Desk>();
  private heartbeat?: NodeJS.Timeout;

  constructor(
    private readonly sessions: SessionService,
    private readonly authorization: AuthorizationService,
  ) {}

  afterInit(): void {
    this.heartbeat = setInterval(() => void this.checkDesks(), HEARTBEAT_MS);
  }

  onModuleDestroy(): void {
    clearInterval(this.heartbeat);
  }

  handleConnection(client: WebSocket): void {
    const timer = setTimeout(
      () => client.close(CLOSE_UNAUTHENTICATED, 'auth_timeout'),
      AUTH_TIMEOUT_MS,
    );
    client.on('close', () => {
      clearTimeout(timer);
      this.desks.delete(client);
    });
    client.on('pong', () => {
      const desk = this.desks.get(client);
      if (desk) desk.alive = true;
    });
    // Chỉ nhận đúng một tin, là tin đăng nhập. Token không đi qua URL vì URL hay bị ghi log.
    client.once('message', (data) => {
      clearTimeout(timer);
      this.join(client, data).catch((error: unknown) => {
        this.logger.error(`Khong mo duoc kenh le tan: ${errorName(error)}`);
        client.close(1011);
      });
    });
  }

  /** Lỗi (throw) thì outbox gửi lại, app bỏ tin trùng theo `eventId`. */
  async push(event: OutboxEvent, signal: AbortSignal): Promise<void> {
    const clients = [...this.desks]
      .filter(([, desk]) => desk.hotelId === event.hotelId)
      .map(([client]) => client);
    const active = await this.closeRevoked(clients);
    signal.throwIfAborted();
    for (const client of active) {
      send(client, event.type, {
        eventId: event.id,
        bookingId: event.bookingId,
        createdAt: event.createdAt,
        // Tính ở máy chủ vì đồng hồ máy quầy có thể sai. App dựa vào đây để khỏi reo đơn cũ.
        ageSeconds: Math.max(
          0,
          Math.round((Date.now() - event.createdAt.getTime()) / 1000),
        ),
      });
    }
  }

  /**
   * Tin báo không qua outbox (không `eventId`, không gửi lại), cho mọi quầy đang nối của
   * khách sạn. App phải tự hỏi lại trạng thái khi nối kênh, vì tin lúc mất kết nối bị mất.
   */
  async notifyHotel(
    hotelId: string,
    event: string,
    data: object = {},
  ): Promise<void> {
    const clients = [...this.desks]
      .filter(([, desk]) => desk.hotelId === hotelId)
      .map(([client]) => client);
    for (const client of await this.closeRevoked(clients)) {
      send(client, event, data);
    }
  }

  private async join(client: WebSocket, data: RawData): Promise<void> {
    const message = authSchema.safeParse(parseJson(data));
    const user = message.success
      ? await this.sessions.findUser(message.data.data.token)
      : null;
    if (!user) return client.close(CLOSE_UNAUTHENTICATED, 'unauthenticated');
    if (user.mustChangePassword) {
      return client.close(CLOSE_FORBIDDEN, 'password_change_required');
    }
    if (!(await this.authorization.can(StaffPolicy, 'operateBookings', user))) {
      return client.close(CLOSE_FORBIDDEN, 'forbidden');
    }
    // Máy có thể đã ngắt trong lúc chờ database; thêm vào lúc này thì không ai gỡ ra nữa.
    if (client.readyState !== WebSocket.OPEN) return;
    const { hotelId, sessionId } = user;
    this.desks.set(client, { hotelId, sessionId, alive: true });
    send(client, 'ready', { heartbeatSeconds: HEARTBEAT_MS / 1000 });
  }

  /** Đăng xuất, khoá tài khoản, đổi vai trò đều thu hồi phiên: ngắt luôn kênh đang mở. */
  private async closeRevoked(clients: WebSocket[]): Promise<WebSocket[]> {
    const sessionOf = (client: WebSocket) => this.desks.get(client)?.sessionId;
    const ids = clients.map(sessionOf).filter((id) => id !== undefined);
    if (ids.length === 0) return [];
    const active = await this.sessions.findActiveIds(ids);
    return clients.filter((client) => {
      const id = sessionOf(client);
      if (id === undefined) return false; // vừa ngắt trong lúc chờ
      if (active.has(id)) return true;
      this.desks.delete(client);
      client.close(CLOSE_UNAUTHENTICATED, 'session_ended');
      return false;
    });
  }

  private async checkDesks(): Promise<void> {
    for (const [client, desk] of this.desks) {
      if (!desk.alive) {
        client.terminate();
        continue;
      }
      desk.alive = false;
      client.ping();
      // Trình duyệt không thấy ping, nên cần thêm tin này để app tự biết mình rớt mạng.
      send(client, 'heartbeat', {});
    }
    try {
      await this.closeRevoked([...this.desks.keys()]);
    } catch (error) {
      this.logger.warn(`Khong kiem tra duoc phien: ${errorName(error)}`);
    }
  }
}

function send(client: WebSocket, event: string, data: object): void {
  if (client.readyState !== WebSocket.OPEN) return;
  // Gửi lỗi nghĩa là kết nối đã đứt: sự kiện 'close' sẽ dọn, app nối lại rồi tải danh sách.
  client.send(JSON.stringify({ event, data }), () => {});
}

function parseJson(data: RawData): unknown {
  try {
    // Mặc định của ws là Buffer. Không ghi nội dung ra log vì có token.
    return JSON.parse((data as Buffer).toString('utf8'));
  } catch {
    return null;
  }
}

const errorName = (error: unknown) =>
  error instanceof Error ? error.name : 'khong ro';
