import { Module, OnApplicationBootstrap } from '@nestjs/common';
import { AlertCoreModule } from '../alert/alert-core.module.js';
import { OutboxModule } from '../outbox/outbox.module.js';
import { OutboxWorker } from '../outbox/outbox.worker.js';
import { StaffModule } from '../staff/staff.module.js';
import { EscalationWorker } from './escalation.worker.js';
import { FrontDeskGateway } from './front-desk.gateway.js';

/**
 * Nạp module này là bắt đầu rút sự kiện khỏi outbox và (nếu có ALERT_PROVIDER) báo lại
 * bằng tin nhắn. Chỉ ServerModule được nạp.
 */
@Module({
  imports: [OutboxModule, StaffModule, AlertCoreModule],
  providers: [FrontDeskGateway, EscalationWorker],
})
export class NotificationModule implements OnApplicationBootstrap {
  constructor(
    private readonly worker: OutboxWorker,
    private readonly frontDesk: FrontDeskGateway,
    private readonly escalation: EscalationWorker,
  ) {}

  onApplicationBootstrap(): void {
    this.worker.start((event, signal) => this.frontDesk.push(event, signal));
    this.escalation.start();
  }
}
