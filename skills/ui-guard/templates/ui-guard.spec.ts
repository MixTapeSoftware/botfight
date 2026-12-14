// ui-guard: deterministic checks that catch UI regressions.
// Set up and maintained by the ui-guard skill (https://github.com/MixTapeSoftware/botfight).
//
// For every page and viewport width in ui-guard.config.json it checks:
//   1. layout invariants (no baseline): sideways scrolling, covered controls,
//      tracked elements missing or cut off, layout shift while loading;
//   2. structure: the accessibility tree, against an .aria.yml baseline;
//   3. positions: where each tracked element sits, against a .geometry.json baseline;
//   4. pixels, for pages with "screenshot": true, against a .png baseline.
//
// Only a person updates baselines: UI_GUARD_UPDATE=1 npx playwright test -c playwright.ui-guard.config.ts
import { test, expect, type Page } from '@playwright/test';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';

type Tracked = string | { id: string; minWidth?: number; maxWidth?: number };
type PageSpec = { name: string; path: string; ready?: string; track?: Tracked[]; screenshot?: boolean };
type Config = {
  viewports: number[];
  height: number;
  frozenTime: string;
  clsMax: number;
  tolerance: { movePx: number; resizePct: number };
  pages: PageSpec[];
};
type Box = { x: number; y: number; w: number; h: number; firstScreen: boolean };
type Boxes = Record<string, Box | null>;

const dir = resolve(process.env.UI_GUARD_DIR ?? 'ui-guard');
const cfg: Config = JSON.parse(readFileSync(join(dir, 'ui-guard.config.json'), 'utf8'));
const baselines = resolve(process.env.UI_GUARD_BASELINE_DIR ?? join(dir, 'baselines'));
const update = process.env.UI_GUARD_UPDATE === '1';

const FREEZE_MOTION = '*,*::before,*::after{animation:none!important;transition:none!important;caret-color:transparent!important}';

function trackedAt(spec: PageSpec, width: number): string[] {
  return (spec.track ?? []).flatMap((t) =>
    typeof t === 'string' ? [t] : width >= (t.minWidth ?? 0) && width <= (t.maxWidth ?? Infinity) ? [t.id] : [],
  );
}

// Layout invariants: problems that are wrong whatever the baseline says.
async function invariants(page: Page, ids: string[]): Promise<string[]> {
  return page.evaluate((ids) => {
    const out: string[] = [];
    const de = document.documentElement;
    const vw = de.clientWidth;
    const vh = window.innerHeight;
    const name = (el: Element) => {
      const id = el.getAttribute('data-testid');
      if (id) return `"${id}"`;
      const tag = el.tagName.toLowerCase();
      const kind =
        el.getAttribute('role') ??
        ({ a: 'link', button: 'button', input: 'field', select: 'dropdown', textarea: 'text box' } as Record<string, string>)[tag];
      if (!kind) return `another element (<${tag}${el.id ? ` id="${el.id}"` : ''}>)`;
      const text = (el.getAttribute('aria-label') || el.textContent || '').trim().replace(/\s+/g, ' ').slice(0, 40);
      return `the ${kind}${text ? ` "${text}"` : ''}`;
    };

    if (de.scrollWidth > vw + 1) out.push(`the page scrolls sideways: content is ${de.scrollWidth}px wide in a ${vw}px window`);

    // A point outside an ancestor that clips overflow is hidden, not covered
    // (a collapsed menu, an off-screen carousel slide).
    const clipped = (el: Element, x: number, y: number) => {
      for (let p = el.parentElement; p && p !== document.body && p !== de; p = p.parentElement) {
        const st = getComputedStyle(p);
        if (st.overflowX === 'visible' && st.overflowY === 'visible') continue;
        const c = p.getBoundingClientRect();
        if (x < c.left || x >= c.right || y < c.top || y >= c.bottom) return true;
      }
      return false;
    };

    // A control in the first screen whose centre is covered by another element cannot be clicked there.
    const controls = 'a[href],button,input:not([type=hidden]),select,textarea,[role=button],[role=link],[role=tab]';
    for (const el of document.querySelectorAll(controls)) {
      const r = el.getBoundingClientRect();
      if (r.width < 2 || r.height < 2) continue;
      const st = getComputedStyle(el);
      if (st.visibility === 'hidden' || st.pointerEvents === 'none' || st.opacity === '0') continue;
      const cx = r.left + r.width / 2;
      const cy = r.top + r.height / 2;
      if (cx < 0 || cy < 0 || cx >= vw || cy >= vh || clipped(el, cx, cy)) continue;
      const hit = document.elementFromPoint(cx, cy);
      if (hit && hit !== el && !el.contains(hit) && !hit.contains(el)) out.push(`${name(el)} is covered by ${name(hit)}`);
    }

    for (const id of ids) {
      const el = document.querySelector(`[data-testid="${CSS.escape(id)}"]`);
      if (!el) {
        out.push(`"${id}" is missing`);
        continue;
      }
      const r = el.getBoundingClientRect();
      if (r.width < 2 || r.height < 2) out.push(`"${id}" is on the page but takes up no space`);
      else if (r.left < -1) out.push(`"${id}" is cut off at the left edge`);
      else if (r.right > vw + 1) out.push(`"${id}" is cut off at the right edge`);
    }
    return out;
  }, ids);
}

async function geometry(page: Page, ids: string[]): Promise<Boxes> {
  return page.evaluate((ids) => {
    const out: Record<string, { x: number; y: number; w: number; h: number; firstScreen: boolean } | null> = {};
    for (const id of ids) {
      const el = document.querySelector(`[data-testid="${CSS.escape(id)}"]`);
      if (!el) {
        out[id] = null;
        continue;
      }
      const r = el.getBoundingClientRect();
      out[id] = {
        x: Math.round(r.left + window.scrollX),
        y: Math.round(r.top + window.scrollY),
        w: Math.round(r.width),
        h: Math.round(r.height),
        firstScreen: r.width > 0 && r.top < window.innerHeight && r.bottom > 0,
      };
    }
    return out;
  }, ids);
}

// Describe position changes in plain English.
function compare(before: Boxes, after: Boxes, tol: Config['tolerance']): string[] {
  const out: string[] = [];
  for (const id of new Set([...Object.keys(before), ...Object.keys(after)])) {
    const a = before[id] ?? null;
    const b = after[id] ?? null;
    if (!a || !b) {
      if (a) out.push(`"${id}" is gone`);
      else if (b) out.push(`"${id}" is new here`);
      continue;
    }
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const moves: string[] = [];
    if (Math.abs(dy) > tol.movePx) moves.push(`${Math.abs(dy)}px ${dy > 0 ? 'down' : 'up'}`);
    if (Math.abs(dx) > tol.movePx) moves.push(`${Math.abs(dx)}px ${dx > 0 ? 'right' : 'left'}`);
    if (moves.length) out.push(`"${id}" moved ${moves.join(' and ')} (x ${a.x} → ${b.x}, y ${a.y} → ${b.y})`);
    for (const [k, more, less] of [['w', 'wider', 'narrower'], ['h', 'taller', 'shorter']] as const) {
      const pa = a[k];
      const pb = b[k];
      const pct = pa === 0 ? (pb === 0 ? 0 : Infinity) : (Math.abs(pb - pa) / pa) * 100;
      if (pct > tol.resizePct) out.push(`"${id}" got ${Number.isFinite(pct) ? `${Math.round(pct)}% ` : ''}${pb > pa ? more : less} (${pa} → ${pb}px)`);
    }
    if (a.firstScreen !== b.firstScreen)
      out.push(b.firstScreen ? `"${id}" is now visible without scrolling` : `"${id}" now needs scrolling to see; it was visible on load`);
  }
  return out;
}

for (const spec of cfg.pages) {
  for (const width of cfg.viewports) {
    test(`${spec.name} at ${width}px`, async ({ page }) => {
      const ids = trackedAt(spec, width);
      const problems: string[] = [];

      await page.setViewportSize({ width, height: cfg.height });
      await page.clock.setFixedTime(new Date(cfg.frozenTime));
      await page.addInitScript(() => {
        const w = window as unknown as { __uiGuardCls: number };
        w.__uiGuardCls = 0;
        new PerformanceObserver((list) => {
          for (const e of list.getEntries() as unknown as { value: number; hadRecentInput: boolean }[])
            if (!e.hadRecentInput) w.__uiGuardCls += e.value;
        }).observe({ type: 'layout-shift', buffered: true });
      });

      await page.goto(spec.path);
      if (spec.ready) await page.locator(spec.ready).first().waitFor();
      else await page.waitForLoadState('networkidle');
      await page.evaluate(() => document.fonts.ready);
      await page.waitForTimeout(500); // let late layout shifts land before reading them

      const cls = await page.evaluate(() => (window as unknown as { __uiGuardCls: number }).__uiGuardCls);
      if (cls > cfg.clsMax) problems.push(`content jumped while loading: layout shift ${cls.toFixed(3)} is over the ${cfg.clsMax} limit`);

      await page.addStyleTag({ content: FREEZE_MOTION });
      problems.push(...(await invariants(page, ids)));

      const boxes = await geometry(page, ids);
      const file = join(baselines, `${spec.name}-${width}.geometry.json`);
      if (update) {
        mkdirSync(baselines, { recursive: true });
        writeFileSync(file, `${JSON.stringify(boxes, null, 2)}\n`);
      } else if (!existsSync(file)) {
        problems.push('no position baseline yet: a person runs the update command to create one');
      } else {
        problems.push(...compare(JSON.parse(readFileSync(file, 'utf8')) as Boxes, boxes, cfg.tolerance));
      }

      await expect.soft(page.locator('body'), 'page structure changed').toMatchAriaSnapshot({ name: `${spec.name}-${width}.aria.yml` });
      if (spec.screenshot) await expect.soft(page, 'pixels changed').toHaveScreenshot(`${spec.name}-${width}.png`, { fullPage: true });

      expect(problems.map((p) => `At ${width}px on ${spec.name}: ${p}`), 'ui-guard found layout changes').toEqual([]);
    });
  }
}
