#!/usr/bin/env bash
set -euo pipefail

run() { /usr/bin/time -p "$@"; }
: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR for capture evidence}"
RUNTIME_DIR="${RUNTIME_DIR:-/home/runner/work/_temp/omgithub-runtime}"
PLAYWRIGHT_HOME="${HOME}/.local/share/omgithub-playwright"

run mkdir -p "$CAPTURE_DIR"
run test -s "$PLAYWRIGHT_HOME/linux.json"
run test -s "$PLAYWRIGHT_HOME/display"
export DISPLAY="${DISPLAY:-:$(run cat "$PLAYWRIGHT_HOME/display")}"
export CAPTURE_URL CAPTURE_DIR PLAYWRIGHT_HOME
run node <<'NODE'
const fs = require('node:fs');
const path = require('node:path');
const { createRequire } = require('node:module');
const requireFromPw = createRequire(path.join(process.env.PLAYWRIGHT_HOME, 'package.json'));
let chromium;
try {
  ({ chromium } = requireFromPw('playwright'));
} catch (error) {
  console.error(`Playwright is unavailable: ${error.message}`);
  process.exit(75);
}
const url = process.env.CAPTURE_URL;
const output = process.env.CAPTURE_DIR;
let target;
try { target = new URL(url); } catch (error) { console.error(`Invalid CAPTURE_URL: ${error.message}`); process.exit(1); }
const config = JSON.parse(fs.readFileSync(path.join(process.env.PLAYWRIGHT_HOME, 'linux.json'), 'utf8'));
let browser;
let defect = false;
const transient = message => { const error = new Error(message); error.exitCode = 75; throw error; };
(async () => {
  try {
    try {
      browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 });
    } catch (error) {
      transient(`Browser launch failed: ${error.message}`);
    }
    for (const [name, width, height, isMobile] of [
      ['desktop', 1440, 900, false],
      ['mobile', 390, 844, true],
    ]) {
      let page;
      try {
        page = await browser.newPage({ viewport: { width, height }, isMobile, hasTouch: isMobile });
        page.setDefaultTimeout(15000);
      } catch (error) {
        transient(`Could not create ${name} page: ${error.message}`);
      }
      const pageErrors = [];
      page.on('pageerror', error => pageErrors.push(error.message));
      page.on('response', response => {
        try {
          if (new URL(response.url()).origin === target.origin && response.status() >= 400) {
            pageErrors.push(`HTTP ${response.status()} for ${response.url()}`);
          }
        } catch { /* Ignore non-URL internal browser responses. */ }
      });
      let response;
      try {
        response = await page.goto(url, { waitUntil: 'load', timeout: 45000 });
      } catch (error) {
        transient(`Navigation to ${url} failed: ${error.message}`);
      }
      if (!response || !response.ok()) {
        const status = response?.status();
        if (!status || [408, 429, 500, 502, 503, 504].includes(status)) transient(`Temporary preview response: HTTP ${status || 'no response'}`);
        pageErrors.push(`Preview returned HTTP ${status}`);
      }
      try {
        await page.locator('body').waitFor({ state: 'visible', timeout: 15000 });
        await page.waitForFunction(() => document.readyState === 'complete' && document.body.innerText.trim().length > 0, null, { timeout: 15000 });
        await page.waitForTimeout(1200);
      } catch (error) {
        pageErrors.push(`Rendered content did not become ready: ${error.message}`);
      }
      // A black/transparent game canvas is a rendering failure even if the HTML shell loaded.
      const canvasResult = await page.evaluate(() => {
        const canvas = document.querySelector('canvas');
        if (!canvas || canvas.width < 2 || canvas.height < 2) return { present: false, painted: false };
        try {
          const pixels = canvas.getContext('2d').getImageData(0, 0, canvas.width, canvas.height).data;
          let painted = false;
          for (let i = 3; i < pixels.length; i += 4) {
            if (pixels[i] > 0) { painted = true; break; }
          }
          return { present: true, painted };
        } catch { return { present: true, painted: false }; }
      }).catch(() => ({ present: false, painted: false }));
      if (!canvasResult.present || !canvasResult.painted) pageErrors.push('Game canvas is missing or has not rendered pixels.');
      const start = page.locator('#go');
      if (await start.count().catch(() => 0)) {
        try { await start.click({ timeout: 3000 }); await page.waitForTimeout(350); }
        catch (error) { pageErrors.push(`Game start control did not respond: ${error.message}`); }
      }
      const screenshotPath = path.join(output, `final-${name}.png`);
      try {
        await page.screenshot({ path: screenshotPath, fullPage: false, timeout: 30000 });
        console.log(`Saved ${screenshotPath}`);
      } catch (error) {
        if (!browser.isConnected() || error.name === 'TimeoutError') transient(`Could not capture ${name}: ${error.message}`);
        pageErrors.push(`Screenshot failed: ${error.message}`);
      }
      if (pageErrors.length) {
        defect = true;
        console.error(`${name} rendering defects: ${pageErrors.join('; ')}`);
      }
      await page.close().catch(error => { defect = true; console.error(`Could not close ${name} page: ${error.message}`); });
    }
  } catch (error) {
    console.error(error.message || error);
    process.exitCode = error.exitCode || 1;
  } finally {
    if (browser) {
      try { await browser.close(); }
      catch (error) { console.error(`Could not close capture browser: ${error.message}`); process.exitCode ||= 75; }
    }
  }
  if (!process.exitCode && defect) process.exitCode = 1;
})();
NODE
