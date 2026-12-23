import {
  Body,
  Controller,
  Get,
  Header,
  HttpCode,
  Ip,
  Post,
  UseGuards,
} from '@nestjs/common';
import { CurrentUser, Public } from '@nestjs/authentication';
import { Can } from '@nestjs/authorization';
import { ThrottlerGuard } from '@nestjs/throttler';
import { AuthService } from './auth.service.js';
import { AllowTemporaryPassword } from './staff-session.auth.js';
import {
  type ChangePassword,
  changePasswordSchema,
  type Login,
  loginSchema,
} from './staff.schemas.js';
import type { StaffUser } from './staff.types.js';

@Controller('auth')
export class AuthController {
  constructor(private readonly auth: AuthService) {}

  @Public()
  @UseGuards(ThrottlerGuard)
  @Post('login')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  login(@Body({ schema: loginSchema }) body: Login, @Ip() ip?: string) {
    return this.auth.login(body, ip);
  }

  @Can.Anyone()
  @AllowTemporaryPassword()
  @Get('me')
  me(@CurrentUser() user: StaffUser) {
    const { id, hotelId, code, displayName, role, permissions } = user;
    const { mustChangePassword } = user;
    return {
      id,
      hotelId,
      code,
      displayName,
      role,
      permissions,
      mustChangePassword,
    };
  }

  @Can.Anyone()
  @AllowTemporaryPassword()
  @Post('logout')
  @HttpCode(204)
  async logout(@CurrentUser() user: StaffUser): Promise<void> {
    await this.auth.logout(user);
  }

  @Can.Anyone()
  @AllowTemporaryPassword()
  @Post('change-password')
  @HttpCode(204)
  async changePassword(
    @CurrentUser() user: StaffUser,
    @Body({ schema: changePasswordSchema }) body: ChangePassword,
    @Ip() ip?: string,
  ): Promise<void> {
    await this.auth.changePassword(user, body, ip);
  }
}
