const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const root = path.join(__dirname, '..');

test('frontend build produces index.html, app.js, and style.css', () => {
  execFileSync(process.execPath, [path.join(root, 'build.js')], { cwd: root });
  for (const file of ['index.html', 'app.js', 'style.css']) {
    const filePath = path.join(root, 'dist', file);
    assert.ok(fs.existsSync(filePath), `expected dist/${file} to exist`);
  }
});

test('frontend app uses relative /api path and avoids innerHTML for order rows', () => {
  const appJs = fs.readFileSync(path.join(root, 'src', 'app.js'), 'utf8');
  assert.ok(appJs.includes("const API = '/api'"), 'expected relative /api base path');
  assert.ok(!appJs.includes('localhost:3000'), 'must not hardcode localhost:3000');
  assert.ok(!appJs.includes('li.innerHTML'), 'must not render order data via li.innerHTML');
});
