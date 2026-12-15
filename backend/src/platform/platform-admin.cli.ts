import { NestFactory } from '@nestjs/core';
import { AppModule } from '../app.module.js';
import { platformCommandSchema } from './platform.schemas.js';
import { PlatformAdminService } from './platform-admin.service.js';
import { PLATFORM_SESSION_HOURS } from './platform-session.service.js';

// npm run platform:admin grant <ma> "<ten hien thi>"
// npm run platform:admin revoke <ma>
const [command, code, displayName] = process.argv.slice(2);
const input = platformCommandSchema.safeParse(
  command === 'revoke' ? { command, code } : { command, code, displayName },
);

if (!input.success) {
  console.error(
    [
      'Cach dung:',
      '  npm run platform:admin grant <ma> "<ten hien thi>"   cap quyen quan tri he thong, in token moi',
      '  npm run platform:admin revoke <ma>                   thoi quyen, dang xuat moi phien',
    ].join('\n'),
  );
  process.exitCode = 1;
} else {
  const app = await NestFactory.createApplicationContext(AppModule, {
    logger: ['error', 'warn'],
  });
  try {
    const admins = app.get(PlatformAdminService);
    if (input.data.command === 'grant') {
      const result = await admins.grant(input.data);
      console.log(
        `${result.created ? 'Da tao' : 'Da cap lai'} quyen quan tri he thong cho ${input.data.code}. Phien cu (neu co) da bi thu hoi.`,
      );
      console.log(
        `Token, chi hien mot lan, dung ${PLATFORM_SESSION_HOURS} gio (den ${result.expiresAt.toISOString()}):`,
      );
      console.log(result.token);
    } else {
      const result = await admins.revoke(input.data.code);
      console.log(
        `Da thoi quyen quan tri he thong ${input.data.code}, dang xuat ${result.sessionsRevoked} phien.`,
      );
    }
  } catch (error) {
    console.error(error instanceof Error ? error.message : 'Loi khong ro');
    process.exitCode = 1;
  } finally {
    await app.close();
  }
}
