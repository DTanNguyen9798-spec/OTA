import { Module, OnApplicationBootstrap } from '@nestjs/common';
import { AlertCoreModule } from '../alert/alert-core.module.js';
import { OutboxModule } from '../outbox/outbox.module.js';
import { OutboxWorker } from '../outbox/outbox.worker.js';
import { PushModule } from '../push/push.module.js';
import { PushNotifier } from '../push/push.notifier.js';
import { StaffModule } from '../staff/staff.module.js';
import { EscalationWorker } from './escalation.worker.js';
import { FrontDeskGateway } from './front-desk.gateway.js';

/**
 * Nạp module này là bắt đầu rút sự kiện khỏi outbox và (nếu có ALERT_PROVIDER) báo lại
 * bằng tin nhắn, báo đơn mới qua FCM (nếu có khoá). Chỉ ServerModule được nạp.
 */
@Module({
  imports: [OutboxModule, StaffModule, AlertCoreModule, PushModule],
  providers: [FrontDeskGateway, EscalationWorker],
})
export class NotificationModule implements OnApplicationBootstrap {
  constructor(
    private readonly worker: OutboxWorker,
    private readonly frontDesk: FrontDeskGateway,
    private readonly escalation: EscalationWorker,
    private readonly push: PushNotifier,
  ) {}

  onApplicationBootstrap(): void {
    this.worker.start(async (event, signal) => {
      await this.frontDesk.push(event, signal);
      // Sau WebSocket, và chỉ khi WebSocket xong: outbox gửi lại thì không thành hai thông báo.
      this.push.dispatch(event);
    });
    // Hết hạn mức tin trong ngày: báo quầy biết tin nhắn dự phòng đang tắt (chuông vẫn reo).
    this.escalation.onDailyLimit((hotelId) => {
      this.frontDesk
        .notifyHotel(hotelId, 'alert.daily_limit_reached')
        .catch(() => {});
    });
    this.escalation.start();
  }
}
