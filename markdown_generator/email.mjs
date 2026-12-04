// email.mjs — built page.html → email-safe OUT.email.html (mdgen.py email; it writes the .eml).
//   node email.mjs NODE_DIR page.html OUT [--lint]   stdout: {"subject", "text"}   stderr: warnings
//   node email.mjs NODE_DIR --serve SOCKET           warm Chrome worker (exits after 10 min idle)
// Inline styles only (no <style>/<script>/SVG/classes), diagrams/math → PNG,
// colored blocks → 1-cell tables (Outlook's Word engine). Warnings → stderr.
import { chmodSync, readFileSync, statSync, unlinkSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { createServer } from 'node:net';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const NODE_DIR = process.argv[2];
const req = createRequire(join(NODE_DIR, 'package.json'));
const load = (spec) => import(pathToFileURL(req.resolve(spec)).href);
const { default: puppeteer } = await load('puppeteer');
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const CHROME_ARGS = [
  '--no-first-run', '--no-default-browser-check', '--disable-extensions',
  '--disable-background-networking', '--disable-sync', '--disable-default-apps', '--mute-audio',
];
const EMAIL_CSS_PATH = fileURLToPath(new URL('targets/email.css', import.meta.url));
const EMAIL_CSS = readFileSync(EMAIL_CSS_PATH, 'utf8');
const SELF_PATH = fileURLToPath(import.meta.url);
const fileSig = (p) => { const s = statSync(p); return `${Math.floor(s.mtimeMs / 1000)}:${s.size}`; };
const SIG = `${fileSig(SELF_PATH)}|${fileSig(EMAIL_CSS_PATH)}`;

let cachedDoIUseEmail = null;
async function getDoIUseEmail() {
  if (!cachedDoIUseEmail) {
    const m = await load('doiuse-email');   // resolves to the CommonJS build
    cachedDoIUseEmail = m.doIUseEmail || m.default.doIUseEmail;
  }
  return cachedDoIUseEmail;
}

async function renderEmail(browser, src, out, lint) {
  const warnings = [];
  const warn = (m) => warnings.push(`email: ${m}`);
  const page = await browser.newPage();
  try {
    await page.setViewport({ width: 760, height: 1000, deviceScaleFactor: 2 });
    await page.goto(pathToFileURL(src).href, { waitUntil: 'load' });
    // email = light: a dark theme (tokyo-night, dracula …) falls back to the default palette,
    // since clients and replies put it on white. Then targets/email.css on top.
    await page.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: 'light' }]);
    await page.evaluate(() => {
      const bg = getComputedStyle(document.documentElement).getPropertyValue('--p-bg').trim();   // #rrggbb
      const [r, g, b] = /^#[0-9a-f]{6}$/i.test(bg) ? [1, 3, 5].map((i) => parseInt(bg.slice(i, i + 2), 16)) : [255, 255, 255];
      // <div class="doc THEME"> is an empty marker the CSS reads via :root:has(.THEME), not a wrapper
      const doc = document.querySelector('.doc');
      if (doc && 0.2126 * r + 0.7152 * g + 0.0722 * b < 128) doc.className = 'doc';
    });
    await page.addStyleTag({ content: EMAIL_CSS });

    // 1. screen-only UI out; top-level <svg> (mermaid, dot, d2, math) marked for screenshots
    const { subject, shotMeta } = await page.evaluate(() => {
      document.querySelectorAll('pre a[href^="#cb"], script, .copy-btn, .anchor, #TOC, nav, .pagebreak')
        .forEach((e) => e.remove());
      document.querySelectorAll('.codeblock').forEach((w) => w.replaceWith(...w.childNodes));
      const shotMeta = [];
      document.querySelectorAll('svg').forEach((s, i) => {
        if (s.parentElement.closest('svg')) return;
        const id = String(i);
        s.setAttribute('data-shot', id);
        shotMeta.push({ id, inline: /^inline/.test(getComputedStyle(s.parentElement).display) });   // inline math
      });
      return { subject: document.title, shotMeta };
    });
    const shots = {};
    if (shotMeta.length) {
      const els = await page.$$('[data-shot]');
      for (let i = 0; i < els.length; i++) {
        const el = els[i], meta = shotMeta[i];
        const box = await el.boundingBox();
        if (!box || box.width < 1) continue;
        shots[meta.id] = { b64: await el.screenshot({ encoding: 'base64' }),
                           w: Math.round(box.width), h: Math.round(box.height), inline: meta.inline };
      }
    }

    // 2. inline computed styles, ::before/::after → real text, colored blocks → tables,
    //    Nerd Font language/alert/callout icons → 2× retina PNGs (recipients don't need the font)
    const { html, text } = await page.evaluate(async (shots) => {
      await document.fonts.ready;
      await Promise.all([
        document.fonts.load('26px "Hack Nerd Font"').catch(() => {}),
        document.fonts.load('26px "Hack Nerd Font Mono"').catch(() => {}),
      ]);
      const text = document.body.innerText;
      const PROPS = ['color', 'background-color', 'font-family', 'font-size', 'font-weight', 'font-style',
        'text-decoration-line', 'list-style-type', 'line-height', 'text-align', 'vertical-align',
        'padding-top', 'padding-right', 'padding-bottom', 'padding-left', 'margin-top', 'margin-bottom',
        'border-top', 'border-right', 'border-bottom', 'border-left', 'border-collapse'];
      const INHERITED = new Set(['color', 'font-family', 'font-size', 'font-weight', 'font-style',
        'line-height', 'text-align', 'list-style-type']);
      const SKIP = /^(0px|none|normal|auto|transparent|rgba\(0, 0, 0, 0\)|0px none .*|baseline|start|separate)$/;
      const PUA = /[-]|[\u{F0000}-\u{FFFFD}]/gu;   // Nerd Font icons: recipients lack the font
      const MONO = "Menlo, Consolas, 'Courier New', monospace";
      // keep the theme's stack (Georgia headings stay serif), minus fonts recipients won't have
      const fontFix = (f) => {
        const keep = f.split(',').map((x) => x.trim()).filter((x) => !/nerd/i.test(x));
        if (/monospace/.test(f) && !keep.some((x) => /consolas/i.test(x))) keep.splice(-1, 0, 'Consolas');
        return keep.join(', ') || 'Arial, sans-serif';
      };
      // rgb()/rgba() → hex, alpha blended onto white (Outlook has no rgba)
      const hex = (c) => {
        if (!c) return '#000000';
        if (/^#[0-9a-f]{6}$/i.test(c.trim())) return c.trim().toLowerCase();
        const m = c.match(/[\d.]+/g);
        if (!m) return '#000000';
        const [r, g, b, a = 1] = m.map(Number);
        return '#' + [r, g, b].map((v) => Math.round(255 - a * (255 - v)).toString(16).padStart(2, '0')).join('');
      };

      const rootStyle = getComputedStyle(document.documentElement);
      const pal = (name, fallback) => hex(rootStyle.getPropertyValue(name).trim() || fallback);
      const PAL = {
        accent: pal('--p-accent', '#2b6cb0'), accent2: pal('--p-accent2', '#1f5190'),
        dim: pal('--p-dim', '#5b6779'), text: pal('--p-text', '#1a1a1a'),
        well: pal('--p-well', '#f5f6f7'), s0: pal('--p-s0', '#f7fbff'), s1: pal('--p-s1', '#e8edf5'),
        rule: pal('--p-rule', '#cfd8e6'), info: pal('--p-info', '#0b66c3'),
        success: pal('--p-success', '#15803d'), successTint: pal('--p-success-tint', '#eff6f1'),
        warning: pal('--p-warning', '#b45309'),
        danger: pal('--p-danger', '#b91c1c'), dangerTint: pal('--p-danger-tint', '#faefef'),
      };

      // Mid-tone language icon colors (legible on both light headers AND Outlook Dark Mode)
      const LANG_COLORS = {
        bash: '#2e8540', sh: '#2e8540', zsh: '#2e8540', shell: '#2e8540', console: '#2e8540',
        python: '#3776ab', lua: '#3b6fd4', c: '#2563eb', cpp: '#2563eb', csharp: '#6d28d9',
        javascript: '#c2850c', jsx: '#0284c7', typescript: '#2f74c0', tsx: '#2f74c0',
        rust: '#c84b11', go: '#0891b2', ruby: '#cc342d', java: '#d9532f', kotlin: '#7c3aed',
        html: '#d94f26', css: '#2563eb', json: '#b45309', yaml: '#b91c1c', toml: '#b45309',
        ini: '#64748b', sql: '#0e7490', dockerfile: '#0284c7', diff: '#7c3aed', log: '#d97706',
        file: '#475569', markdown: '#4f46e5', vim: '#16a34a', nix: '#5277c3', swift: '#e85d38',
        php: '#6e73b5', perl: '#2563eb', elixir: '#7c3aed', graphql: '#db2777', hcl: '#7c3aed',
        zig: '#d97706', cmake: '#0284c7', makefile: '#b45309', powershell: '#2563eb',
        xml: '#d97706', latex: '#0f766e', scala: '#dc2626', haskell: '#7c3aed', dart: '#0284c7',
        r: '#2563eb',
      };
      const EXTRA_LANG_ICONS = {
        file: '\uf15b', path: '\uf15b', env: '\uf462', dotenv: '\uf462', http: '\uf0ac',
        nginx: '\ue776', systemd: '\uf013', csv: '\uf1c3', tsv: '\uf1c3',
      };
      const ALERT_ICONS = {
        note: '\uea74', tip: '\u{f0336}', important: '\uf06a', warning: '\uf071', caution: '\u{f140c}',
      };
      const CALLOUT_ICONS = {
        tldr: '\uf0e7', summary: '\uf03a', decision: '\uf0e8', risk: '\uf071', breaking: '\uf06a',
        deprecated: '\uf05e', action: '\uf058', example: '\uf0eb', question: '\uf059',
        rollback: '\uf0e2', perf: '\uf0e4',
      };

      // Lift very dark icon colors (e.g. #0b3d91 navy, #475569 slate) so transparent PNGs
      // stay legible on BOTH light headers and Outlook Dark Mode charcoal surfaces.
      const dualModeColor = (c) => {
        const h = hex(c);
        let [r, g, b] = [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
        const lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
        if (lum < 0.18) {
          const boost = Math.min(0.45, (0.22 - lum) * 2.2);
          // preserve hue while lifting brightness
          const max = Math.max(r, g, b, 1);
          const scale = Math.min(255 / max, 1 + boost * 1.4);
          r = Math.min(255, Math.round(r * scale + 35 * boost));
          g = Math.min(255, Math.round(g * scale + 35 * boost));
          b = Math.min(255, Math.round(b * scale + 35 * boost));
        }
        return '#' + [r, g, b].map((v) => v.toString(16).padStart(2, '0')).join('');
      };

      // Render a Nerd Font glyph to a tightly cropped, auto-centered 2× retina PNG (cached).
      const glyphCache = new Map();
      const renderGlyphPng = (glyph, colorHex, cssSize) => {
        if (!glyph) return null;
        const safeColor = dualModeColor(colorHex);
        const key = `${glyph}|${safeColor}|${cssSize}`;
        if (glyphCache.has(key)) return glyphCache.get(key);
        const S = 72;
        const scratch = document.createElement('canvas');
        scratch.width = S; scratch.height = S;
        const ctx = scratch.getContext('2d', { willReadFrequently: true });
        ctx.clearRect(0, 0, S, S);
        ctx.fillStyle = safeColor;
        ctx.font = '32px "Hack Nerd Font", "Hack Nerd Font Mono"';
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillText(glyph, S / 2, S / 2);
        const data = ctx.getImageData(0, 0, S, S).data;
        let minX = S, minY = S, maxX = -1, maxY = -1;
        for (let y = 0; y < S; y++) {
          for (let x = 0; x < S; x++) {
            if (data[(y * S + x) * 4 + 3] > 14) {
              if (x < minX) minX = x;
              if (x > maxX) maxX = x;
              if (y < minY) minY = y;
              if (y > maxY) maxY = y;
            }
          }
        }
        if (maxX < minX || maxY < minY) {
          glyphCache.set(key, null);
          return null;
        }
        const bw = maxX - minX + 1, bh = maxY - minY + 1;
        const outH = cssSize * 2;
        const pad = 2;
        const innerH = outH - pad * 2;
        const scale = Math.min(innerH / bh, (outH * 1.35 - pad * 2) / bw);
        const drawW = bw * scale, drawH = bh * scale;
        const outW = Math.max(outH, Math.ceil((drawW + pad * 2) / 2) * 2);
        const out = document.createElement('canvas');
        out.width = outW; out.height = outH;
        const octx = out.getContext('2d');
        octx.imageSmoothingEnabled = true;
        octx.imageSmoothingQuality = 'high';
        octx.drawImage(scratch, minX, minY, bw, bh, (outW - drawW) / 2, (outH - drawH) / 2, drawW, drawH);
        const res = { src: out.toDataURL('image/png'), w: Math.round(outW / 2), h: cssSize };
        glyphCache.set(key, res);
        return res;
      };

      // Build a tight 1-row borderless table aligning an icon PNG and label text in both OWA and Word
      const iconLabelRow = (icon, labelHtml, gapPx = 6, marginBottom = '0') => {
        const t = document.createElement('table');
        t.setAttribute('cellpadding', '0'); t.setAttribute('cellspacing', '0');
        t.setAttribute('style', `border-collapse:collapse;margin:0 0 ${marginBottom} 0`);
        const tr = t.insertRow();
        if (icon) {
          const tdI = tr.insertCell();
          tdI.setAttribute('valign', 'middle');
          tdI.setAttribute('style', `padding:0 ${gapPx}px 0 0;line-height:1;vertical-align:middle`);
          const img = document.createElement('img');
          img.src = icon.src; img.width = icon.w; img.height = icon.h; img.alt = '';
          img.setAttribute('style', `display:block;width:${icon.w}px;height:${icon.h}px;border:0`);
          tdI.append(img);
        }
        const tdT = tr.insertCell();
        tdT.setAttribute('valign', 'middle');
        tdT.setAttribute('style', 'padding:0;line-height:1.25;vertical-align:middle');
        tdT.innerHTML = labelHtml;
        return t;
      };

      const root = document.body;
      // photos: their laid-out size as width/height (Outlook drops max-width; a 1400px PNG would overflow)
      root.querySelectorAll('img').forEach((img) => {
        const w = Math.round(img.getBoundingClientRect().width), h = Math.round(img.getBoundingClientRect().height);
        if (w) { img.width = w; img.height = h; }
      });
      // badges: &nbsp; inside the tint stands in for padding (Outlook drops it), tint = 16% of the text colour
      root.querySelectorAll('.badge').forEach((el) => {
        const [r, g, b] = getComputedStyle(el).color.match(/[\d.]+/g).map(Number);
        el.style.backgroundColor = `rgb(${[r, g, b].map((v) => Math.round(v * 0.16 + 255 * 0.84)).join(',')})`;
        el.prepend('\u00a0'); el.append('\u00a0');
      });
      // task checkboxes: color ☑ green and ☐ muted so task lists scan clearly
      root.querySelectorAll('.task-box').forEach((b) => {
        const done = b.classList.contains('done');
        const sp = document.createElement('span');
        sp.textContent = done ? '☑ ' : '☐ ';
        sp.style.color = done ? PAL.success : PAL.dim;
        sp.style.fontWeight = '700';
        b.replaceWith(sp);
      });
      // task lists → plain lines: Outlook ignores list-style:none and would add bullets
      root.querySelectorAll('.task-list > ul').forEach((ul) => {
        const box = document.createElement('div');
        for (const li of [...ul.children]) {
          const d = document.createElement('div');
          d.className = 'task-item';
          d.append(...li.childNodes);
          box.append(d);
        }
        ul.replaceWith(box);
      });
      // ```diff blocks: theme :root:has(.doc) syntax rules override pandoc's diff classes;
      // color +/-/@@ lines directly so diff stays red/green/blue across every theme
      root.querySelectorAll('div.code[data-lang="diff"] pre code').forEach((code) => {
        const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
        code.innerHTML = code.textContent.split('\n').map((line) => {
          const e = esc(line);
          if (line.startsWith('@@')) return `<span style="color:${PAL.info};font-weight:700">${e}</span>`;
          if (line.startsWith('+') && !line.startsWith('+++')) return `<span style="color:${PAL.success};background-color:${PAL.successTint}">${e}</span>`;
          if (line.startsWith('-') && !line.startsWith('---')) return `<span style="color:${PAL.danger};background-color:${PAL.dangerTint}">${e}</span>`;
          return e;
        }).join('\n');
      });
      // ```log blocks: highlight [ERROR]/[WARN]/[INFO]/[OK]/[DEBUG] tokens while keeping every newline
      root.querySelectorAll('div.code[data-lang="log"] pre code').forEach((code) => {
        const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
        const LOG_RE = /(\[(?:ERROR|FATAL|CRIT(?:ICAL)?)\]|\[(?:WARN(?:ING)?)\]|\[INFO\]|\[(?:OK|PASS(?:ED)?)\]|\[(?:DEBUG|TRACE)\])/g;
        const colorFor = (tok) => {
          if (/ERROR|FATAL|CRIT/.test(tok)) return PAL.danger;
          if (/WARN/.test(tok)) return PAL.warning;
          if (/INFO/.test(tok)) return PAL.info;
          if (/OK|PASS/.test(tok)) return PAL.success;
          return PAL.dim;
        };
        code.innerHTML = esc(code.textContent).replace(LOG_RE, (m) =>
          `<span style="color:${colorFor(m)};font-weight:700">${m}</span>`);
      });
      for (const el of [...root.querySelectorAll('*')]) {
        for (const pos of ['::before', '::after']) {
          const cs = getComputedStyle(el, pos);
          let c = cs.content;
          if (!c || c === 'none' || c === 'normal' || cs.display === 'none') continue;
          c = c.replace(/^"|"$/g, '').replace(/" "/g, '').replace(/\\"/g, '"').replace(PUA, '').trim();
          if (!c) continue;
          const s = document.createElement(cs.display === 'block' ? 'div' : 'span');
          s.textContent = c;
          s.style.cssText = `color:${cs.color};font-size:${cs.fontSize};font-weight:${cs.fontWeight};` +
            `font-family:${fontFix(cs.fontFamily)};margin-bottom:${cs.marginBottom}`;
          pos === '::before' ? el.prepend(s) : el.append(s);
        }
      }
      // Snapshot alert / callout metadata before style inlining strips classes
      const alertMeta = new Map();
      for (const kind of Object.keys(ALERT_ICONS)) {
        root.querySelectorAll(`div.${kind} > div.title`).forEach((titleEl) => {
          const cs = getComputedStyle(titleEl);
          alertMeta.set(titleEl, {
            glyph: ALERT_ICONS[kind], color: hex(cs.color),
            font: fontFix(cs.fontFamily).replace(/"/g, "'"), size: cs.fontSize,
            text: titleEl.textContent.trim(),
          });
        });
      }
      const calloutMeta = new Map();
      root.querySelectorAll('div.callout > div.callout-title').forEach((titleEl) => {
        const parent = titleEl.parentElement;
        const kind = Object.keys(CALLOUT_ICONS).find((k) => parent.classList.contains(k));
        const cs = getComputedStyle(titleEl);
        calloutMeta.set(titleEl, {
          glyph: kind ? CALLOUT_ICONS[kind] : null, color: hex(cs.color),
          font: fontFix(cs.fontFamily).replace(/"/g, "'"), size: cs.fontSize,
          text: titleEl.textContent.trim().toUpperCase(),
        });
      });
      // read every computed style before changing anything (mutations shift the cascade)
      // Outlook (Word) drops color/font/size on block elements (div, p, h1-6, th) and keeps them
      // on <span>: each block's own text style is recorded here and put on a span (step below).
      // It also gives an unset paragraph margin ~14pt "auto" spacing: block margins are always written.
      const BLOCKISH = /^(block|list-item|table-cell|flex|grid|flow-root)$/;
      const styles = new Map();
      for (const el of [root, ...root.querySelectorAll('*')]) {
        if (el.closest('[data-shot]') && !el.hasAttribute('data-shot')) continue;
        const cs = getComputedStyle(el), pcs = el.parentElement && getComputedStyle(el.parentElement);
        const blockish = BLOCKISH.test(cs.display);
        const decl = [];
        for (const p of PROPS) {
          let v = cs.getPropertyValue(p);
          if (INHERITED.has(p) && pcs && el !== root && pcs.getPropertyValue(p) === v) continue;
          if (!INHERITED.has(p) && SKIP.test(v) && !(blockish && p.startsWith('margin-'))) continue;
          if (p.startsWith('border-') && / 0px |^0px/.test(v)) continue;
          if (p === 'font-family') v = fontFix(v);
          if (p === 'line-height') decl.push('mso-line-height-rule:exactly');
          decl.push(`${p}:${v.replace(/"/g, "'")}`);
        }
        const textStyle = blockish && `color:${cs.color};font-family:${fontFix(cs.fontFamily).replace(/"/g, "'")};` +
          `font-size:${cs.fontSize};font-weight:${cs.fontWeight}` + (cs.fontStyle === 'italic' ? ';font-style:italic' : '');
        styles.set(el, { decl: decl.join(';'), bg: cs.backgroundColor, block: cs.display === 'block', text: textStyle,
                         margins: `${cs.marginTop} 0 ${cs.marginBottom}` });
      }
      for (const [el, { decl }] of styles) decl ? el.setAttribute('style', decl) : el.removeAttribute('style');
      for (const el of root.querySelectorAll('[data-shot]')) {
        const s = shots[el.getAttribute('data-shot')];
        if (!s) { el.remove(); continue; }
        const img = document.createElement('img');
        img.src = 'data:image/png;base64,' + s.b64;
        img.width = s.w; img.height = s.h; img.alt = 'diagram';
        img.style.cssText = s.inline ? `width:${s.w}px;height:auto;border:0;vertical-align:middle`
          : `display:block;width:${s.w}px;max-width:100%;height:auto;border:0`;
        el.replaceWith(img);
      }
      // each block's runs of text + inline elements → <span style="its text style"> (see above)
      for (const [el, { text: textStyle }] of styles) {
        if (!textStyle || !el.isConnected || el.closest('pre')) continue;   // <pre>: Word keeps its lines only unwrapped
        let run = [];
        const flush = () => {
          if (run.some((n) => n.nodeType === 1 || n.textContent.trim())) {
            const span = document.createElement('span');
            span.setAttribute('style', textStyle);
            run[0].before(span);
            span.append(...run);
          }
          run = [];
        };
        for (const n of [...el.childNodes]) {
          const inline = n.nodeType === 3 || (n.nodeType === 1 && !BLOCKISH.test(getComputedStyle(n).display)
            && n.tagName !== 'TABLE');
          if (inline) run.push(n); else flush();
        }
        flush();
      }
      // a block's spacing as a fixed-height spacer: Outlook ignores margins on tables
      const spacer = (h) => {
        const d = document.createElement('div');
        d.setAttribute('style', `height:${h};line-height:${h};font-size:1px;mso-line-height-rule:exactly;margin:0`);
        d.innerHTML = '&nbsp;';
        return d;
      };
      // Replace alert & callout titles with crisp 2× icon + label rows
      for (const [titleEl, m] of alertMeta) {
        if (!titleEl.isConnected) continue;
        const icon = renderGlyphPng(m.glyph, m.color, 16);
        const safeText = m.text.replace(/&/g, '&amp;').replace(/</g, '&lt;');
        const row = iconLabelRow(icon,
          `<span style="color:${m.color};font-family:${m.font};font-size:${m.size};font-weight:700">${safeText}</span>`,
          7, '6px');
        titleEl.replaceWith(row);
      }
      for (const [titleEl, m] of calloutMeta) {
        if (!titleEl.isConnected) continue;
        const icon = renderGlyphPng(m.glyph, m.color, 14);
        const safeText = m.text.replace(/&/g, '&amp;').replace(/</g, '&lt;');
        const row = iconLabelRow(icon,
          `<span style="color:${m.color};font-family:${m.font};font-size:${m.size};font-weight:700;letter-spacing:0.06em">${safeText}</span>`,
          6, '6px');
        titleEl.replaceWith(row);
      }
      // Code blocks (<div class="code" data-lang="...">): unified 2-row table card with 2× language icon
      root.querySelectorAll('div.code').forEach((codeDiv) => {
        const labelEl = codeDiv.querySelector(':scope > .code-label');
        const pre = codeDiv.querySelector('pre');
        if (!labelEl || !pre) return;
        const lang = (codeDiv.getAttribute('data-lang') || labelEl.textContent || '').trim().toLowerCase();
        const glyph = (labelEl.getAttribute('data-icon') || '').trim() || EXTRA_LANG_ICONS[lang] || '';
        const iconColor = LANG_COLORS[lang] || PAL.accent;
        const icon = renderGlyphPng(glyph, iconColor, 15);
        const safeLang = (lang || labelEl.textContent.trim()).replace(/&/g, '&amp;').replace(/</g, '&lt;');

        const t = document.createElement('table');
        t.setAttribute('width', '100%'); t.setAttribute('cellpadding', '0'); t.setAttribute('cellspacing', '0');
        t.setAttribute('style', 'border-collapse:collapse;margin:0');

        const tdHead = t.insertRow().insertCell();
        tdHead.setAttribute('bgcolor', PAL.s1);
        tdHead.setAttribute('data-wrapped', '');
        tdHead.setAttribute('style',
          `background-color:${PAL.s1};border-top:1px solid ${PAL.rule};border-left:3px solid ${dualModeColor(iconColor)};` +
          `border-right:1px solid ${PAL.rule};border-bottom:1px solid ${PAL.rule};padding:6px 12px`);
        tdHead.append(iconLabelRow(icon,
          `<span style="color:${PAL.dim};font-family:${MONO};font-size:12px;font-weight:700;letter-spacing:0.03em">${safeLang}</span>`,
          7, '0'));

        const tdBody = t.insertRow().insertCell();
        tdBody.setAttribute('bgcolor', PAL.well);
        tdBody.setAttribute('data-wrapped', '');
        tdBody.setAttribute('style',
          `background-color:${PAL.well};border-left:1px solid ${PAL.rule};border-right:1px solid ${PAL.rule};` +
          `border-bottom:1px solid ${PAL.rule};padding:11px 14px`);
        pre.setAttribute('style', `margin:0;font-family:${MONO};font-size:13px;line-height:1.45`);
        tdBody.append(pre);

        codeDiv.replaceWith(t);
        t.before(spacer('10px'));
        t.after(spacer('12px'));
      });
      // metric tiles (::: stats): Outlook drops border/padding on <li> and border-spacing → one row of cells
      root.querySelectorAll('.stats ul').forEach((ul) => {
        const t = document.createElement('table');
        t.setAttribute('width', '100%'); t.setAttribute('cellpadding', '0'); t.setAttribute('cellspacing', '0');
        t.style.cssText = 'border-collapse:collapse;margin:0';
        const tr = t.insertRow(), lis = [...ul.children];
        // widths in % that leave room for the gaps (tiles at 50%+50% squeezed an 8px gap cell to 1px)
        const tile = Math.floor((100 - 2 * (lis.length - 1)) / lis.length);
        const gapW = lis.length > 1 ? `${((100 - tile * lis.length) / (lis.length - 1)).toFixed(1)}%` : '0';
        lis.forEach((li, i) => {
          if (i) { const gap = tr.insertCell(); gap.setAttribute('width', gapW); gap.style.cssText = `width:${gapW};font-size:1px`; gap.innerHTML = '&nbsp;'; }
          const td = tr.insertCell();
          td.setAttribute('width', `${tile}%`); td.setAttribute('valign', 'top');
          td.setAttribute('style', (li.getAttribute('style') || '').replace(/margin-(top|bottom):[^;]*;?/g, ''));
          li.querySelector('strong')?.after(document.createElement('br'));   // number above its label
          td.append(...li.childNodes);
        });
        const { marginTop: mt, marginBottom: mb } = ul.style;
        ul.replaceWith(t);
        if (parseFloat(mt) > 0) t.before(spacer(mt));
        if (parseFloat(mb) > 0) t.after(spacer(mb));
      });
      // Word engine ignores padding/background on div/pre: outermost colored block → 1-cell table
      for (const [el, { bg, block, margins }] of styles) {
        if (!el.isConnected || !block || el === root || el.parentElement.closest('[data-wrapped]')) continue;
        const hasBg = bg && bg !== 'rgba(0, 0, 0, 0)';
        if (!hasBg && !/border-left:[1-9]/.test(el.getAttribute('style') || '')) continue;
        const t = document.createElement('table');
        t.setAttribute('width', '100%'); t.setAttribute('cellpadding', '0'); t.setAttribute('cellspacing', '0');
        t.style.cssText = 'border-collapse:collapse;margin:0';
        const td = t.insertRow().insertCell();
        if (hasBg) td.setAttribute('bgcolor', hex(bg));
        td.setAttribute('style', el.getAttribute('style'));
        td.setAttribute('data-wrapped', '');
        el.style.cssText = el.tagName === 'PRE' ? `margin:0;font-family:${MONO};font-size:13px` : 'margin:0';
        el.replaceWith(t);
        td.append(el);
        const [mt, , mb] = margins.split(' ');
        if (parseFloat(mt) > 0) t.before(spacer(mt));
        if (parseFloat(mb) > 0) t.after(spacer(mb));
      }
      // HTML5 tags → div / span (unknown to the Word engine; <details> opens: no JS in mail)
      root.querySelectorAll('figure, figcaption, header, footer, section, article, aside, main, nav, details, summary, mark, time').forEach((e) => {
        const d = document.createElement(/^(MARK|TIME)$/.test(e.tagName) ? 'span' : 'div');
        d.setAttribute('style', e.getAttribute('style') || '');
        d.append(...e.childNodes);
        e.replaceWith(d);
      });
      root.querySelectorAll('table:not([cellpadding])').forEach((t) => { t.setAttribute('cellpadding', '6'); t.setAttribute('cellspacing', '0'); });
      root.querySelectorAll('.doc').forEach((m) => { if (!m.children.length) m.remove(); });   // theme marker, now inlined
      for (const el of [root, ...root.querySelectorAll('*')]) {
        for (const a of [...el.attributes]) if (/^(class|id|data-|aria-|role$)/.test(a.name)) el.removeAttribute(a.name);
      }
      root.style.maxWidth = '720px';
      root.style.padding = '0';
      // 720px column: Outlook web drops max-width on a div, keeps it on a table
      const html = '<table width="100%" cellpadding="0" cellspacing="0" style="width:100%;max-width:720px;border-collapse:collapse">' +
        `<tr><td><div style="${root.getAttribute('style').replace(/"/g, "'")}">${root.innerHTML}</div></td></tr></table>`
        .replace(/(\d+\.\d+)px/g, (_, n) => Math.round(+n) + 'px')
        .replace(/rgba?\([\d., ]+\)/g, hex);
      return { html, text };
    }, shots);

    // Word markers: Outlook on the web / new Outlook strip color, size and font from pasted HTML
    // unless it comes from Word (seen 2026-12-03: title band went black-on-navy, all text Calibri 12pt)
    const doc = '<!DOCTYPE html><html xmlns:o="urn:schemas-microsoft-com:office:office" ' +
      'xmlns:w="urn:schemas-microsoft-com:office:word" xmlns="http://www.w3.org/TR/REC-html40"><head><meta charset="utf-8">' +
      '<meta name="ProgId" content="Word.Document"><meta name="viewport" content="width=device-width"></head>' +
      `<body style="margin:0;padding:16px;background:#ffffff">${html}</body></html>`;
    writeFileSync(out + '.email.html', doc);

    // 3. self-check: anything clients drop; caniemail lint (doiuse-email) when --lint is set
    const cidHtml = doc.replace(/data:image\/png;base64,[A-Za-z0-9+/=]+/g, 'cid:img@mdo');   // as the .eml has it
    for (const [re, why] of [[/<svg/g, 'SVG'], [/<style/g, '<style>'], [/<[^>]*\sclass=/g, 'class='], [/<script/g, '<script>'],
      [/rgba?\(/g, 'rgb() color'], [/var\(--/g, 'CSS variable']]) {
      const n = (cidHtml.match(re) || []).length;
      if (n) warn(`${n}x ${why} left in the output`);
    }
    if (lint) {
      try {
        const doIUseEmail = await getDoIUseEmail();
        for (const c of ['outlook.windows', 'outlook.macos', 'gmail.desktop-webmail']) {
          for (const e of new Set(doIUseEmail(cidHtml, { emailClients: [c] }).errors || [])) warn(e);
        }
      } catch (e) {
        warn(`caniemail lint skipped (${e.code || e.message})`);
      }
    }
    return { subject, text, warnings };
  } finally {
    await page.close();
  }
}

if (process.argv[3] === '--serve') {
  const sockPath = process.argv[4];
  const IDLE_MS = 10 * 60 * 1000;
  try { unlinkSync(sockPath); } catch {}
  const browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: CHROME_ARGS });
  let server;
  let closing = false;
  const shutdown = async () => {
    if (closing) return;
    closing = true;
    try { server?.close(); } catch {}
    try { unlinkSync(sockPath); } catch {}
    try { await browser.close(); } catch {}
    process.exit(0);
  };
  let timer = setTimeout(shutdown, IDLE_MS);
  const bump = () => { clearTimeout(timer); timer = setTimeout(shutdown, IDLE_MS); };
  browser.on('disconnected', shutdown);
  process.on('SIGTERM', shutdown);
  process.on('SIGINT', shutdown);

  server = createServer((conn) => {
    let buf = '';
    conn.setEncoding('utf8');
    conn.on('data', async (chunk) => {
      buf += chunk;
      const nl = buf.indexOf('\n');
      if (nl === -1) return;
      const line = buf.slice(0, nl);
      buf = buf.slice(nl + 1);
      bump();
      let reqMsg;
      try { reqMsg = JSON.parse(line); } catch (e) {
        conn.end(JSON.stringify({ ok: false, error: 'bad json' }) + '\n');
        return;
      }
      if (reqMsg.sig && reqMsg.sig !== SIG) {
        conn.end(JSON.stringify({ ok: false, stale: true }) + '\n', shutdown);
        return;
      }
      try {
        const res = await renderEmail(browser, reqMsg.src, reqMsg.out, !!reqMsg.lint);
        conn.end(JSON.stringify({ ok: true, ...res }) + '\n');
      } catch (e) {
        conn.end(JSON.stringify({ ok: false, error: String(e.stack || e.message || e) }) + '\n');
      }
    });
  });
  server.listen(sockPath, () => {
    try { chmodSync(sockPath, 0o600); } catch {}
  });
} else {
  const [, , , SRC, OUT, ...rest] = process.argv;
  const lint = rest.includes('--lint');
  const browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: CHROME_ARGS });
  try {
    const { subject, text, warnings } = await renderEmail(browser, SRC, OUT, lint);
    for (const w of warnings) process.stderr.write(w + '\n');
    process.stdout.write(JSON.stringify({ subject, text }));
  } finally {
    await browser.close();
  }
}
