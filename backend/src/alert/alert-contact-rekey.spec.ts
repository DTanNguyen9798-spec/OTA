import { parseRekeyArgs, REKEY_USAGE } from './alert-contact-rekey.js';

describe('parseRekeyArgs', () => {
  it('khong co tham so thi ghi that', () => {
    expect(parseRekeyArgs([], {})).toEqual({ dryRun: false });
  });

  it('--dry-run qua `npm run alert:rekey -- --dry-run`', () => {
    expect(parseRekeyArgs(['--dry-run'], {})).toEqual({ dryRun: true });
  });

  it('npm nuot co (thieu --) thi van chay thu, khong ghi that', () => {
    expect(parseRekeyArgs([], { npm_config_dry_run: 'true' })).toEqual({
      dryRun: true,
    });
  });

  it.each(['', 'false'])('npm_config_dry_run=%j thi ghi that', (value) => {
    expect(parseRekeyArgs([], { npm_config_dry_run: value })).toEqual({
      dryRun: false,
    });
  });

  it.each([['--dryrun'], ['--dry-run', 'x'], ['--force']])(
    'tu choi tham so la %j',
    (...argv) => {
      expect(parseRekeyArgs(argv, {})).toEqual({ error: REKEY_USAGE });
    },
  );
});
