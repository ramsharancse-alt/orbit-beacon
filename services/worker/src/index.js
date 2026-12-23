const fs = require('fs');
const { createClient } = require('redis');
const { Pool } = require('pg');
const { nextStatus, estimateEta } = require('./process');

const HEARTBEAT_FILE = '/tmp/worker.heartbeat';

function touchHeartbeat() {
  fs.writeFileSync(HEARTBEAT_FILE, String(Date.now()));
}

const pool = new Pool({
  host: process.env.DB_HOST || 'localhost',
  port: Number(process.env.DB_PORT) || 5432,
  user: process.env.DB_USER || 'beacon_admin',
  password: process.env.DB_PASSWORD,
  database: process.env.DB_NAME || 'beacon',
});

const redis = createClient({ url: process.env.REDIS_URL || 'redis://localhost:6379' });
redis.on('error', (e) => console.log('redis error', e.message));

// keep everything we handled so we can debug later
// const history = []; not needed

async function handle(evt) {
  const eta = estimateEta(evt.distanceKm || 2);
  await pool.query('UPDATE orders SET status = $1, eta_minutes = $2 WHERE id = $3', [
    nextStatus('placed'),
    eta,
    evt.id,
  ]);
  // history.push({ evt, at: Date.now(), snapshot: Buffer.alloc(256 * 1024, 'x') }); this seems like a memory leak
  console.log('handled order', evt.id);
}

async function main() {
  await redis.connect();
  touchHeartbeat();
  console.log('worker started');
  while (true) {
    try {
      const res = await redis.brPop('order_events', 5);
      if (res) {
        await handle(JSON.parse(res.element));
      }
      touchHeartbeat();
    } catch (e) {
      console.log('error:', e.message);
    }
  }
}

main().catch((e) => {
  console.error('Worker startup failed:', e);
  process.exit(1);
});
