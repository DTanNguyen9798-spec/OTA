import { readFile } from 'node:fs/promises';
import pg from 'pg';

const sql = await readFile(new URL('./seeds/dev.sql', import.meta.url), 'utf8');
const client = new pg.Client({ connectionString: process.env.DATABASE_URL });
await client.connect();
try {
  await client.query(sql);
  const { rows } = await client.query('SELECT count(*)::int AS n FROM rooms');
  console.log(`Seed xong. Tong so phong: ${rows[0].n}`);
} finally {
  await client.end();
}
