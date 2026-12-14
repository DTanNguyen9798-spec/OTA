import { Module, OnApplicationBootstrap } from '@nestjs/common';
import { OutboxModule } from '../outbox/outbox.module.js';
import { OutboxWorker } from '../outbox/outbox.worker.js';
import { StaffModule } from '../staff/staff.module.js';
import { FrontDeskGateway } from './front-desk.gateway.js';

/** Nạp module này là bắt đầu rút sự kiện khỏi outbox. Chỉ ServerModule được nạp. */
@Module({
  imports: [OutboxModule, StaffModule],
  providers: [FrontDeskGateway],
})
export class NotificationModule implements OnApplicationBootstrap {
  constructor(
    private readonly worker: OutboxWorker,
    private readonly frontDesk: FrontDeskGateway,
  ) {}

  onApplicationBootstrap(): void {
    this.worker.start((event, signal) => this.frontDesk.push(event, signal));
  }
}
