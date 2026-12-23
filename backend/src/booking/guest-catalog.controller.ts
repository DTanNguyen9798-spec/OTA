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
import { DEFAULT_BOOKING_RULES } from '../hotel/booking-rules.js';
import { idSchema } from '../staff/staff.schemas.js';
import { OptionalDeviceHash } from './device-key.js';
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
 * Tìm phòng cho app Khách: không đăng nhập, chỉ đọc. Mã máy không bắt buộc, chỉ để tính
 * lại chỗ máy đó đang giữ, không lưu, không log. Không nhận và không lưu vị trí của khách:
 * khu vực do khách chọn tay.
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

  /** Mức quy tắc nhận khách mặc định, để app hiển thị ô chọn giờ trước lần tìm đầu. */
  @Get('rules')
  @Header('Cache-Control', 'public, max-age=300')
  rules() {
    return { ...DEFAULT_BOOKING_RULES };
  }

  // Số phòng còn đổi theo từng lần giữ chỗ và theo máy đang hỏi: không cho lưu tạm.
  @Get('hotels')
  @Header('Cache-Control', 'no-store')
  hotels(
    @Query({ schema: hotelSearchSchema }) query: HotelSearch,
    @OptionalDeviceHash() device: Buffer | null,
  ) {
    return this.catalog.hotels(query, device);
  }

  @Get('hotels/:id/offers')
  @Header('Cache-Control', 'no-store')
  offers(
    @Param('id', { schema: idSchema }) id: string,
    @Query({ schema: offersQuerySchema }) query: OffersQuery,
    @OptionalDeviceHash() device: Buffer | null,
  ) {
    return this.catalog.offers(id, query, device);
  }
}
