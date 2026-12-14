// Playwright config for ui-guard. Set up by the ui-guard skill.
import { defineConfig, devices } from '@playwright/test';

const update = process.env.UI_GUARD_UPDATE === '1';
// compare-base.sh points this at another commit's baselines.
const baselines = process.env.UI_GUARD_BASELINE_DIR ?? '{testDir}/baselines';
const baseURL = process.env.UI_GUARD_BASE_URL ?? 'http://localhost:3000';

export default defineConfig({
  testDir: process.env.UI_GUARD_DIR ?? './ui-guard', // compare-base.sh sets this
  testMatch: 'ui-guard.spec.ts',
  outputDir: 'test-results/ui-guard',
  fullyParallel: true,
  retries: 0, // a flaky check must show up, not pass on a retry
  updateSnapshots: update ? 'all' : 'none',
  expect: {
    toHaveScreenshot: { pathTemplate: `${baselines}/{arg}{ext}`, animations: 'disabled', caret: 'hide' },
    toMatchAriaSnapshot: { pathTemplate: `${baselines}/{arg}{ext}` },
  },
  use: {
    ...devices['Desktop Chrome'], // Chromium only: layout-shift timing is a Chromium API
    baseURL,
    deviceScaleFactor: 1,
    locale: 'en-US',
    timezoneId: 'UTC',
    colorScheme: 'light',
    contextOptions: { reducedMotion: 'reduce' },
  },
  webServer: {
    command: 'npm run start', // the command that serves the app with fixed test data
    url: baseURL,
    // Always start a fresh server with fixed data; a server already on the port
    // may be another checkout or real data. UI_GUARD_REUSE_SERVER=1 opts in.
    reuseExistingServer: process.env.UI_GUARD_REUSE_SERVER === '1',
    timeout: 120_000,
  },
});
