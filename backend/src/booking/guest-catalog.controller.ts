import {
  Controller,
  Get,
  Header,
  Param,
  Query,
  UseGuards,
} from '@nestjs/common';
import { Public } from '@nestjs/authentication';
import { Throttle, ThrottlerGuard } from '@nestjs/throttler';
import { idSchema } from '../staff/staff.schemas.js';
import {
  type HotelSearch,
  hotelSearchSchema,
  type OffersQuery,
  offersQuerySchema,
} from './guest.schemas.js';
import { GuestCatalogService } from './guest-catalog.service.js';

/** Một IP được gọi bao nhiêu lần mỗi phút, đếm riêng từng route. */
export const CATALOG_LIMIT_PER_MINUTE = 60;

/**
 * Tìm phòng cho app Khách: không đăng nhập, không cần mã máy, chỉ đọc. Không nhận và
 * không lưu vị trí của khách: khu vực do khách chọn tay.
 */
@Controller('public')
@Public()
@UseGuards(ThrottlerGuard)
@Throttle({ default: { limit: CATALOG_LIMIT_PER_MINUTE, ttl: 60_000 } })
export class GuestCatalogController {
  constructor(private readonly catalog: GuestCatalogService) {}

  @Get('areas')
  @Header('Cache-Control', 'public, max-age=300')
  areas() {
    return this.catalog.areas();
  }

  // Số phòng còn đổi theo từng lần giữ chỗ: không cho lưu tạm.
  @Get('hotels')
  @Header('Cache-Control', 'no-store')
  hotels(@Query({ schema: hotelSearchSchema }) query: HotelSearch) {
    return this.catalog.hotels(query);
  }

  @Get('hotels/:id/offers')
  @Header('Cache-Control', 'no-store')
  offers(
    @Param('id', { schema: idSchema }) id: string,
    @Query({ schema: offersQuerySchema }) query: OffersQuery,
  ) {
    return this.catalog.offers(id, query);
  }
}
