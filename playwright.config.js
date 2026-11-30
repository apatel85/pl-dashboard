// Minimal Playwright config. Uses the pre-installed Chromium instead of
// downloading one; auto-detects the build (path differs between environments).
const { defineConfig } = require('@playwright/test');
const fs = require('fs'), path = require('path');

function findChrome() {
  if (process.env.PW_CHROME) return process.env.PW_CHROME;
  const root = '/opt/pw-browsers';
  try {
    for (const d of fs.readdirSync(root).filter(n => /^chromium-\d+$/.test(n)).sort().reverse())
      for (const sub of fs.readdirSync(path.join(root, d))) {
        const p = path.join(root, d, sub, 'chrome');
        if (fs.existsSync(p)) return p;
      }
  } catch (e) {}
  return undefined; // fall back to Playwright's own browser
}

module.exports = defineConfig({
  testDir: './tests',
  testMatch: /regression\.spec\.js/,
  use: { launchOptions: { executablePath: findChrome() } },
});
