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
    const { html, text, evalStats } = await page.evaluate(async (shots) => {
      await document.fonts.ready;
      await Promise.all([
        document.fonts.load('26px "Hack Nerd Font"').catch(() => {}),
        document.fonts.load('26px "Hack Nerd Font Mono"').catch(() => {}),
      ]);

      // Build clean, structured text/plain BEFORE DOM mutations (preserves URLs, tables, lists, charts)
      const buildPlainText = (rootEl) => {
        const inlineText = (node) => {
          if (node.nodeType === 3) return node.nodeValue.replace(/\s+/g, ' ');
          if (node.nodeType !== 1) return '';
          const tag = node.tagName;
          if (tag === 'BR') return '\n';
          if (tag === 'SCRIPT' || tag === 'STYLE') return '';
          if (node.classList.contains('task-box')) return node.classList.contains('done') ? '[x] ' : '[ ] ';
          if (tag === 'A') {
            const label = [...node.childNodes].map(inlineText).join('').trim();
            const href = node.getAttribute('href') || '';
            if (/^(https?:|mailto:)/i.test(href) && label !== href) {
              return node.classList.contains('button') ? `[${label}] (${href})` : `${label} (${href})`;
            }
            return label;
          }
          if (tag === 'IMG') {
            const alt = (node.getAttribute('alt') || '').trim();
            return alt ? `[Image: ${alt}]` : '';
          }
          if (node.hasAttribute('data-shot')) {
            return node.closest('.math') ? '[formula]' : '[diagram]';
          }
          return [...node.childNodes].map(inlineText).join('');
        };
        const bar = (pct) => {
          const filled = Math.round((Math.max(0, Math.min(100, pct)) / 100) * 10);
          return '[' + '#'.repeat(filled) + '-'.repeat(10 - filled) + ']';
        };
        const renderTable = (tbl) => {
          const rows = [...tbl.querySelectorAll('tr')].map((tr) =>
            [...tr.children].map((c) => inlineText(c).trim().replace(/\n+/g, ' ')));
          if (!rows.length) return '';
          const cols = Math.max(...rows.map((r) => r.length));
          const widths = Array.from({ length: cols }, (_, i) => Math.max(3, ...rows.map((r) => (r[i] || '').length)));
          const fmt = (r) => r.map((v, i) => (v || '').padEnd(widths[i])).join(' | ').trimEnd();
          const lines = [fmt(rows[0])];
          if (tbl.querySelector('thead') || rows.length > 1) {
            lines.push(widths.map((w) => '-'.repeat(w)).join('-+-'));
            for (const r of rows.slice(1)) lines.push(fmt(r));
          }
          return lines.join('\n') + '\n\n';
        };
        const renderList = (list, depth = 0) => {
          const ordered = list.tagName === 'OL';
          const pad = '  '.repeat(depth);
          const out = [];
          let idx = 1;
          for (const li of [...list.children]) {
            if (li.tagName !== 'LI') continue;
            const nested = [];
            const ownParts = [];
            for (const ch of [...li.childNodes]) {
              if (ch.nodeType === 1 && (ch.tagName === 'UL' || ch.tagName === 'OL')) {
                nested.push(renderList(ch, depth + 1));
              } else {
                ownParts.push(inlineText(ch));
              }
            }
            const line = ownParts.join('').trim();
            const isTask = /^\[[ x]\] /.test(line);
            const prefix = isTask ? '' : (ordered ? `${idx++}. ` : '- ');
            if (line) out.push(pad + prefix + line);
            for (const n of nested) out.push(n);
          }
          return out.join('\n');
        };
        const walk = (node) => {
          if (node.nodeType === 3) return node.nodeValue.trim() ? node.nodeValue.replace(/\s+/g, ' ') : '';
          if (node.nodeType !== 1) return '';
          const tag = node.tagName;
          if (tag === 'SCRIPT' || tag === 'STYLE' || node.classList.contains('doc')) return '';
          if (/^H[1-6]$/.test(tag)) {
            const hashes = '#'.repeat(Number(tag[1]));
            const t = inlineText(node).trim();
            return t ? `${hashes} ${t}\n\n` : '';
          }
          if (tag === 'HR') return '---\n\n';
          if (node.classList.contains('progress')) {
            const lines = [...node.querySelectorAll('.progress-row')].map((r) =>
              `- ${r.getAttribute('data-label')}: ${r.getAttribute('data-val')} ${bar(Number(r.getAttribute('data-pct')) || 0)}`);
            return lines.join('\n') + '\n\n';
          }
          if (node.classList.contains('chart')) {
            const lines = [...node.querySelectorAll('.chart-row')].map((r) =>
              `- ${r.getAttribute('data-label')}: ${r.getAttribute('data-val')} ${bar(Number(r.getAttribute('data-pct')) || 0)}`);
            return lines.join('\n') + '\n\n';
          }
          if (node.classList.contains('steps')) {
            const parts = [...node.querySelectorAll('.step')].map((s) => {
              const st = s.getAttribute('data-state');
              const mark = st === 'done' ? '[x]' : (st === 'active' ? '[>]' : '[ ]');
              return `${mark} ${s.getAttribute('data-label')}`;
            });
            return parts.join(' -> ') + '\n\n';
          }
          if (node.classList.contains('sparkline')) {
            const BLOCKS = '▁▂▃▄▅▆▇█';
            const lines = [...node.querySelectorAll('.spark-row')].map((r) => {
              const vals = (r.getAttribute('data-vals') || '').split(',').map(Number).filter((n) => !Number.isNaN(n));
              const min = Math.min(...vals), max = Math.max(...vals), span = max - min;
              const glyphs = vals.map((v) => BLOCKS[span > 0 ? Math.min(7, Math.floor(((v - min) / span) * 7.99)) : 4]).join('');
              const latest = r.getAttribute('data-latest') || '';
              const delta = r.getAttribute('data-delta') || '';
              return `- ${r.getAttribute('data-label')}: ${glyphs} ${latest}${delta ? ` (${delta})` : ''}`;
            });
            return lines.join('\n') + '\n\n';
          }
          if (node.classList.contains('stats')) {
            const lines = [...node.querySelectorAll('li')].map((li) => {
              const num = li.querySelector('strong')?.textContent.trim() || '';
              const rest = inlineText(li).replace(num, '').trim();
              return `- ${num}${rest ? ' — ' + rest : ''}`;
            });
            return lines.join('\n') + '\n\n';
          }
          if (node.classList.contains('code')) {
            const lang = node.getAttribute('data-lang') || '';
            const code = (node.querySelector('pre')?.textContent || '').replace(/\n$/, '');
            return `\`\`\`${lang}\n${code}\n\`\`\`\n\n`;
          }
          if (tag === 'PRE') {
            return '```\n' + (node.textContent || '').replace(/\n$/, '') + '\n```\n\n';
          }
          if (tag === 'TABLE') return renderTable(node);
          if (tag === 'UL' || tag === 'OL') return renderList(node) + '\n\n';
          if (tag === 'BLOCKQUOTE') {
            const body = [...node.childNodes].map(walk).join('').trim();
            return body.split('\n').map((l) => `> ${l}`).join('\n') + '\n\n';
          }
          if (tag === 'P') {
            const t = inlineText(node).trim();
            return t ? `${t}\n\n` : '';
          }
          if (tag === 'DT') return `${inlineText(node).trim()}\n`;
          if (tag === 'DD') return `  ${inlineText(node).trim()}\n\n`;
          if (node.hasAttribute('data-shot')) return node.closest('.math') ? '[formula]\n\n' : '[diagram]\n\n';
          return [...node.childNodes].map(walk).join('');
        };
        return walk(rootEl).replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim() + '\n';
      };

      const text = buildPlainText(document.body);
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
      // Matte-fills with bgHex when provided: Outlook flattens transparent PNGs onto #ffffff on paste/Word render.
      const glyphCache = new Map();
      const renderGlyphPng = (glyph, colorHex, cssSize, bgHex = null) => {
        if (!glyph) return null;
        const safeColor = dualModeColor(colorHex);
        const matte = bgHex ? hex(bgHex) : '';
        const key = `${glyph}|${safeColor}|${cssSize}|${matte}`;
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
        if (matte) {
          octx.fillStyle = matte;
          octx.fillRect(0, 0, outW, outH);
        }
        octx.imageSmoothingEnabled = true;
        octx.imageSmoothingQuality = 'high';
        octx.drawImage(scratch, minX, minY, bw, bh, (outW - drawW) / 2, (outH - drawH) / 2, drawW, drawH);
        const res = { src: out.toDataURL('image/png'), w: Math.round(outW / 2), h: cssSize };
        glyphCache.set(key, res);
        return res;
      };

      // Build a tight 1-row borderless table aligning an icon PNG and label text in both OWA and Word
      const iconLabelRow = (icon, labelHtml, gapPx = 6, marginBottom = '0', bgHex = null) => {
        const bgCss = bgHex ? `background-color:${bgHex};` : '';
        const t = document.createElement('table');
        t.setAttribute('cellpadding', '0'); t.setAttribute('cellspacing', '0');
        t.setAttribute('style', `${bgCss}border-collapse:collapse;margin:0 0 ${marginBottom} 0`);
        const tr = t.insertRow();
        if (icon) {
          const tdI = tr.insertCell();
          if (bgHex) tdI.setAttribute('bgcolor', bgHex);
          tdI.setAttribute('valign', 'middle');
          tdI.setAttribute('style', `${bgCss}padding:0 ${gapPx}px 0 0;line-height:1;vertical-align:middle`);
          const img = document.createElement('img');
          img.src = icon.src; img.width = icon.w; img.height = icon.h; img.alt = '';
          img.setAttribute('style', `display:block;width:${icon.w}px;height:${icon.h}px;border:0`);
          tdI.append(img);
        }
        const tdT = tr.insertCell();
        if (bgHex) tdT.setAttribute('bgcolor', bgHex);
        tdT.setAttribute('valign', 'middle');
        tdT.setAttribute('style', `${bgCss}padding:0;line-height:1.25;vertical-align:middle`);
        tdT.innerHTML = labelHtml;
        return t;
      };

      const root = document.body;
      // photos: laid-out size as width/height (Outlook drops max-width) + downscale/compress oversized photos
      let imagesOptimized = 0, bytesSaved = 0;
      for (const img of [...root.querySelectorAll('img')]) {
        if (!img.complete) await img.decode().catch(() => {});
        const w = Math.round(img.getBoundingClientRect().width), h = Math.round(img.getBoundingClientRect().height);
        if (w) { img.width = w; img.height = h; }
        if (!img.src.startsWith('data:image/') || !img.naturalWidth || !img.naturalHeight) continue;
        const targetW = Math.min(1440, Math.max((w || img.naturalWidth) * 2, 1));
        // ICC-tagged (Display P3 screenshots/photos): mail clients ignore the profile → faded; canvas bakes it to sRGB
        const head = img.src.slice(img.src.indexOf(',') + 1, img.src.indexOf(',') + 1 + 87380);
        let tagged = false;
        try { tagged = /iCCP|ICC_PROFILE/.test(atob(head)); } catch {}
        if (!tagged && img.naturalWidth <= targetW && img.src.length < 100000) continue;
        try {
          const scale = Math.min(1, targetW / img.naturalWidth);
          const dw = Math.max(1, Math.round(img.naturalWidth * scale));
          const dh = Math.max(1, Math.round(img.naturalHeight * scale));
          const c = document.createElement('canvas');
          c.width = dw; c.height = dh;
          const cx = c.getContext('2d', { willReadFrequently: true });
          cx.imageSmoothingEnabled = true;
          cx.imageSmoothingQuality = 'high';
          cx.drawImage(img, 0, 0, dw, dh);
          const px = cx.getImageData(0, 0, dw, dh).data;
          let hasAlpha = false;
          const step = Math.max(4, Math.floor(px.length / 4 / 4000) * 4);
          for (let i = 3; i < px.length; i += step) {
            if (px[i] < 250) { hasAlpha = true; break; }
          }
          let candidate = hasAlpha ? c.toDataURL('image/png') : c.toDataURL('image/jpeg', 0.85);
          if (tagged && candidate.length >= img.src.length * 0.92 && img.src.startsWith('data:image/png')) candidate = c.toDataURL('image/png');
          if (tagged || candidate.length < img.src.length * 0.92) {
            bytesSaved += Math.round((img.src.length - candidate.length) * 0.75);
            img.src = candidate;
            imagesOptimized++;
          }
        } catch {}
      }
      // badges: &nbsp; inside the tint stands in for padding (Outlook drops it), tint = 16% of the text colour
      root.querySelectorAll('.badge').forEach((el) => {
        const [r, g, b] = getComputedStyle(el).color.match(/[\d.]+/g).map(Number);
        el.style.backgroundColor = `rgb(${[r, g, b].map((v) => Math.round(v * 0.16 + 255 * 0.84)).join(',')})`;
        el.prepend('\u00a0'); el.append('\u00a0');
      });
      // <kbd> keycaps: Outlook drops border/padding on inline tags → padded mono tint chip
      root.querySelectorAll('kbd').forEach((el) => {
        el.style.backgroundColor = PAL.s1;
        el.style.color = PAL.text;
        el.style.fontWeight = '600';
        el.style.border = '0';
        el.style.padding = '0';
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
          const bg = hex(getComputedStyle(titleEl.parentElement).backgroundColor);
          alertMeta.set(titleEl, {
            glyph: ALERT_ICONS[kind], color: hex(cs.color), bg,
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
        const bg = hex(getComputedStyle(parent).backgroundColor);
        calloutMeta.set(titleEl, {
          glyph: kind ? CALLOUT_ICONS[kind] : null, color: hex(cs.color), bg,
          font: fontFix(cs.fontFamily).replace(/"/g, "'"), size: cs.fontSize,
          text: titleEl.textContent.trim().toUpperCase(),
        });
      });
      // Snapshot CTA button styles before inline mutation (Outlook drops padding/bg on bare <a>)
      const buttonMeta = new Map();
      root.querySelectorAll('a.button').forEach((a) => {
        const cs = getComputedStyle(a);
        buttonMeta.set(a, {
          bg: hex(cs.backgroundColor), fg: hex(cs.color), bd: hex(cs.borderTopColor),
          font: fontFix(cs.fontFamily).replace(/"/g, "'"),
          href: a.getAttribute('href') || '#',
          label: a.textContent.replace(/\s+/g, ' ').trim(),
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
        const icon = renderGlyphPng(m.glyph, m.color, 16, m.bg);
        const safeText = m.text.replace(/&/g, '&amp;').replace(/</g, '&lt;');
        const row = iconLabelRow(icon,
          `<span style="color:${m.color};font-family:${m.font};font-size:${m.size};font-weight:700">${safeText}</span>`,
          7, '6px', m.bg);
        titleEl.replaceWith(row);
      }
      for (const [titleEl, m] of calloutMeta) {
        if (!titleEl.isConnected) continue;
        const icon = renderGlyphPng(m.glyph, m.color, 14, m.bg);
        const safeText = m.text.replace(/&/g, '&amp;').replace(/</g, '&lt;');
        const row = iconLabelRow(icon,
          `<span style="color:${m.color};font-family:${m.font};font-size:${m.size};font-weight:700;letter-spacing:0.06em">${safeText}</span>`,
          6, '6px', m.bg);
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
        const icon = renderGlyphPng(glyph, iconColor, 15, PAL.s1);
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
          7, '0', PAL.s1));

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
      // CTA buttons ([Label](url){.button}): bulletproof 1-cell table buttons for Outlook Web + Word
      const makeButtonCell = (m) => {
        const td = document.createElement('td');
        td.setAttribute('bgcolor', m.bg);
        td.setAttribute('data-wrapped', '');
        td.setAttribute('style',
          `background-color:${m.bg};border:1px solid ${m.bd};padding:8px 18px;text-align:center`);
        const a = document.createElement('a');
        a.setAttribute('href', m.href);
        a.setAttribute('style', `color:${m.fg};font-family:${m.font};font-size:14px;font-weight:700;text-decoration:none`);
        const sp = document.createElement('span');
        sp.setAttribute('style', `color:${m.fg};font-family:${m.font};font-size:14px;font-weight:700;text-decoration:none`);
        sp.textContent = m.label;
        a.append(sp);
        td.append(a);
        return td;
      };
      // Paragraph containing only button links → clean horizontal button row table
      for (const p of [...root.querySelectorAll('p')]) {
        const btns = [...p.querySelectorAll('a')].filter((a) => buttonMeta.has(a));
        if (!btns.length) continue;
        const clone = p.cloneNode(true);
        clone.querySelectorAll('a').forEach((a) => a.remove());
        if (!clone.textContent.trim()) {
          const t = document.createElement('table');
          t.setAttribute('cellpadding', '0'); t.setAttribute('cellspacing', '0');
          t.setAttribute('style', 'border-collapse:collapse;margin:0');
          const tr = t.insertRow();
          btns.forEach((b, i) => {
            if (i) {
              const gap = tr.insertCell();
              gap.setAttribute('width', '10');
              gap.setAttribute('style', 'width:10px;font-size:1px');
              gap.innerHTML = '&nbsp;';
            }
            tr.append(makeButtonCell(buttonMeta.get(b)));
          });
          p.replaceWith(t);
          t.before(spacer('8px'));
          t.after(spacer('10px'));
        } else {
          // Inline button mixed with prose → compact padded tint link
          for (const b of btns) {
            const m = buttonMeta.get(b);
            b.setAttribute('style', `background-color:${m.bg};color:${m.fg};font-weight:700;text-decoration:none`);
            b.textContent = `\u00a0${m.label}\u00a0`;
          }
        }
      }
      // Progress meters (::: progress): zero-image percentage-width table bars (Dark Mode + Word safe)
      const makePctBar = (pct, fillHex, trackHex, heightPx) => {
        const p = Math.max(0, Math.min(100, Math.round(pct)));
        const bt = document.createElement('table');
        bt.setAttribute('width', '100%'); bt.setAttribute('cellpadding', '0'); bt.setAttribute('cellspacing', '0');
        bt.setAttribute('style', 'width:100%;border-collapse:collapse;margin:0');
        const tr = bt.insertRow();
        if (p > 0) {
          const tdF = tr.insertCell();
          tdF.setAttribute('width', `${p}%`);
          tdF.setAttribute('bgcolor', fillHex);
          tdF.setAttribute('style', `width:${p}%;background-color:${fillHex};height:${heightPx}px;line-height:${heightPx}px;font-size:1px;mso-line-height-rule:exactly;padding:0`);
          tdF.innerHTML = '&nbsp;';
        }
        if (p < 100) {
          const tdR = tr.insertCell();
          tdR.setAttribute('width', `${100 - p}%`);
          tdR.setAttribute('bgcolor', trackHex);
          tdR.setAttribute('style', `width:${100 - p}%;background-color:${trackHex};height:${heightPx}px;line-height:${heightPx}px;font-size:1px;mso-line-height-rule:exactly;padding:0`);
          tdR.innerHTML = '&nbsp;';
        }
        return bt;
      };
      const bodyFont = fontFix(getComputedStyle(root).fontFamily).replace(/"/g, "'");
      root.querySelectorAll('.progress').forEach((box) => {
        const rows = [...box.querySelectorAll('.progress-row')];
        if (!rows.length) return;
        const barHex = box.classList.contains('ok') ? PAL.success
          : box.classList.contains('warn') ? PAL.warning
          : box.classList.contains('bad') ? PAL.danger
          : box.classList.contains('info') ? PAL.info : PAL.accent;
        const card = document.createElement('table');
        card.setAttribute('width', '100%'); card.setAttribute('cellpadding', '0'); card.setAttribute('cellspacing', '0');
        card.setAttribute('style', 'width:100%;border-collapse:collapse;margin:0');
        const cell = card.insertRow().insertCell();
        cell.setAttribute('bgcolor', PAL.s0);
        cell.setAttribute('data-wrapped', '');
        cell.setAttribute('style', `background-color:${PAL.s0};border:1px solid ${PAL.rule};padding:12px 14px`);
        rows.forEach((r, idx) => {
          if (idx) cell.append(spacer('10px'));
          const pct = Number(r.getAttribute('data-pct')) || 0;
          const lbl = r.getAttribute('data-label') || '';
          const val = r.getAttribute('data-val') || `${pct}%`;
          const hdr = document.createElement('table');
          hdr.setAttribute('width', '100%'); hdr.setAttribute('cellpadding', '0'); hdr.setAttribute('cellspacing', '0');
          hdr.setAttribute('style', 'width:100%;border-collapse:collapse;margin:0');
          const htr = hdr.insertRow();
          const tdL = htr.insertCell();
          tdL.setAttribute('width', '75%'); tdL.setAttribute('align', 'left');
          tdL.setAttribute('style', 'padding:0 0 4px 0');
          tdL.innerHTML = `<span style="color:${PAL.text};font-family:${bodyFont};font-size:13px;font-weight:600">${lbl.replace(/&/g, '&amp;').replace(/</g, '&lt;')}</span>`;
          const tdV = htr.insertCell();
          tdV.setAttribute('width', '25%'); tdV.setAttribute('align', 'right');
          tdV.setAttribute('style', 'padding:0 0 4px 0;text-align:right');
          tdV.innerHTML = `<span style="color:${barHex};font-family:${bodyFont};font-size:13px;font-weight:700">${val.replace(/&/g, '&amp;').replace(/</g, '&lt;')}</span>`;
          cell.append(hdr, makePctBar(pct, barHex, PAL.s1, 8));
        });
        box.replaceWith(card);
        card.before(spacer('10px'));
        card.after(spacer('12px'));
      });
      // Horizontal bar charts (::: chart): zero-image 3-column table (label | bar | value)
      root.querySelectorAll('.chart').forEach((box) => {
        const rows = [...box.querySelectorAll('.chart-row')];
        if (!rows.length) return;
        const card = document.createElement('table');
        card.setAttribute('width', '100%'); card.setAttribute('cellpadding', '0'); card.setAttribute('cellspacing', '0');
        card.setAttribute('style', 'width:100%;border-collapse:collapse;margin:0');
        const cell = card.insertRow().insertCell();
        cell.setAttribute('bgcolor', PAL.s0);
        cell.setAttribute('data-wrapped', '');
        cell.setAttribute('style', `background-color:${PAL.s0};border:1px solid ${PAL.rule};padding:12px 14px`);
        const tbl = document.createElement('table');
        tbl.setAttribute('width', '100%'); tbl.setAttribute('cellpadding', '0'); tbl.setAttribute('cellspacing', '0');
        tbl.setAttribute('style', 'width:100%;border-collapse:collapse;margin:0');
        rows.forEach((r, idx) => {
          const pct = Number(r.getAttribute('data-pct')) || 0;
          const lbl = r.getAttribute('data-label') || '';
          const val = r.getAttribute('data-val') || '';
          const tr = tbl.insertRow();
          const padB = idx < rows.length - 1 ? '8px' : '0';
          const tdL = tr.insertCell();
          tdL.setAttribute('width', '32%'); tdL.setAttribute('valign', 'middle');
          tdL.setAttribute('style', `width:32%;padding:0 10px ${padB} 0;vertical-align:middle`);
          tdL.innerHTML = `<span style="color:${PAL.text};font-family:${bodyFont};font-size:13px;font-weight:600">${lbl.replace(/&/g, '&amp;').replace(/</g, '&lt;')}</span>`;
          const tdB = tr.insertCell();
          tdB.setAttribute('width', '52%'); tdB.setAttribute('valign', 'middle');
          tdB.setAttribute('style', `width:52%;padding:0 10px ${padB} 0;vertical-align:middle`);
          tdB.append(makePctBar(pct, PAL.accent, PAL.s1, 12));
          const tdV = tr.insertCell();
          tdV.setAttribute('width', '16%'); tdV.setAttribute('valign', 'middle'); tdV.setAttribute('align', 'right');
          tdV.setAttribute('style', `width:16%;padding:0 0 ${padB} 0;text-align:right;vertical-align:middle`);
          tdV.innerHTML = `<span style="color:${PAL.accent};font-family:${bodyFont};font-size:13px;font-weight:700">${val.replace(/&/g, '&amp;').replace(/</g, '&lt;')}</span>`;
        });
        cell.append(tbl);
        box.replaceWith(card);
        card.before(spacer('10px'));
        card.after(spacer('12px'));
      });
      // Milestone stepper (::: steps): 1-row percentage table with colored top status bar
      root.querySelectorAll('.steps').forEach((box) => {
        const items = [...box.querySelectorAll('.step')];
        if (!items.length) return;
        const t = document.createElement('table');
        t.setAttribute('width', '100%'); t.setAttribute('cellpadding', '0'); t.setAttribute('cellspacing', '0');
        t.setAttribute('style', 'width:100%;border-collapse:collapse;margin:0');
        const tr = t.insertRow();
        const colW = Math.floor((100 - 2 * (items.length - 1)) / items.length);
        const gapW = items.length > 1 ? `${((100 - colW * items.length) / (items.length - 1)).toFixed(1)}%` : '0';
        items.forEach((st, i) => {
          if (i) {
            const gap = tr.insertCell();
            gap.setAttribute('width', gapW);
            gap.setAttribute('style', `width:${gapW};font-size:1px`);
            gap.innerHTML = '&nbsp;';
          }
          const state = st.getAttribute('data-state') || 'pending';
          const num = st.getAttribute('data-step') || String(i + 1);
          const lbl = (st.getAttribute('data-label') || '').replace(/&/g, '&amp;').replace(/</g, '&lt;');
          const bg = state === 'done' ? PAL.successTint : (state === 'active' ? PAL.s1 : PAL.s0);
          const topBar = state === 'done' ? PAL.success : (state === 'active' ? PAL.accent : PAL.rule);
          const dotColor = state === 'done' ? PAL.success : (state === 'active' ? PAL.accent : PAL.dim);
          const lblColor = state === 'pending' ? PAL.dim : PAL.text;
          const icon = state === 'done' ? '✓' : (state === 'active' ? '●' : '○');
          const statusTag = state === 'done' ? 'DONE' : (state === 'active' ? 'ACTIVE' : `STEP ${num}`);
          const td = tr.insertCell();
          td.setAttribute('width', `${colW}%`); td.setAttribute('valign', 'top');
          td.setAttribute('bgcolor', bg); td.setAttribute('data-wrapped', '');
          td.setAttribute('style',
            `width:${colW}%;background-color:${bg};border-top:3px solid ${topBar};` +
            `border-right:1px solid ${PAL.rule};border-bottom:1px solid ${PAL.rule};border-left:1px solid ${PAL.rule};` +
            'padding:8px 10px;vertical-align:top');
          td.innerHTML =
            `<div style="margin:0 0 3px 0"><span style="color:${dotColor};font-family:${bodyFont};font-size:11px;font-weight:700;letter-spacing:0.04em">${icon} ${statusTag}</span></div>` +
            `<div style="margin:0"><span style="color:${lblColor};font-family:${bodyFont};font-size:13px;font-weight:${state === 'pending' ? '500' : '700'}">${lbl}</span></div>`;
        });
        box.replaceWith(t);
        t.before(spacer('10px'));
        t.after(spacer('12px'));
      });
      // Sparklines (::: sparkline): zero-image vertical bar mini-charts inside a bordered card
      root.querySelectorAll('.sparkline').forEach((box) => {
        const rows = [...box.querySelectorAll('.spark-row')];
        if (!rows.length) return;
        const card = document.createElement('table');
        card.setAttribute('width', '100%'); card.setAttribute('cellpadding', '0'); card.setAttribute('cellspacing', '0');
        card.setAttribute('style', 'width:100%;border-collapse:collapse;margin:0');
        const cell = card.insertRow().insertCell();
        cell.setAttribute('bgcolor', PAL.s0); cell.setAttribute('data-wrapped', '');
        cell.setAttribute('style', `background-color:${PAL.s0};border:1px solid ${PAL.rule};padding:12px 14px`);
        const tbl = document.createElement('table');
        tbl.setAttribute('width', '100%'); tbl.setAttribute('cellpadding', '0'); tbl.setAttribute('cellspacing', '0');
        tbl.setAttribute('style', 'width:100%;border-collapse:collapse;margin:0');
        rows.forEach((r, idx) => {
          const vals = (r.getAttribute('data-vals') || '').split(',').map(Number).filter((n) => !Number.isNaN(n));
          if (vals.length < 2) return;
          const lbl = (r.getAttribute('data-label') || '').replace(/&/g, '&amp;').replace(/</g, '&lt;');
          const latest = (r.getAttribute('data-latest') || '').replace(/&/g, '&amp;').replace(/</g, '&lt;');
          const delta = (r.getAttribute('data-delta') || '').replace(/&/g, '&amp;').replace(/</g, '&lt;');
          const trend = r.getAttribute('data-trend') || 'flat';
          const deltaColor = trend === 'up' ? PAL.success : (trend === 'down' ? PAL.danger : PAL.dim);
          const min = Math.min(...vals), max = Math.max(...vals), span = max - min;
          const padB = idx < rows.length - 1 ? '10px' : '0';
          const tr = tbl.insertRow();
          const tdL = tr.insertCell();
          tdL.setAttribute('width', '34%'); tdL.setAttribute('valign', 'middle');
          tdL.setAttribute('style', `width:34%;padding:0 10px ${padB} 0;vertical-align:middle`);
          tdL.innerHTML = `<span style="color:${PAL.text};font-family:${bodyFont};font-size:13px;font-weight:600">${lbl}</span>`;
          const tdB = tr.insertCell();
          tdB.setAttribute('width', '42%'); tdB.setAttribute('valign', 'bottom');
          tdB.setAttribute('style', `width:42%;padding:0 10px ${padB} 0;vertical-align:bottom`);
          const bt = document.createElement('table');
          bt.setAttribute('width', '100%'); bt.setAttribute('cellpadding', '0'); bt.setAttribute('cellspacing', '0');
          bt.setAttribute('style', 'width:100%;border-collapse:collapse;margin:0');
          const btr = bt.insertRow();
          const barW = `${Math.floor(100 / vals.length)}%`;
          vals.forEach((v, bi) => {
            const hPx = span > 0 ? Math.max(4, Math.round(4 + ((v - min) / span) * 22)) : 14;
            const fill = bi === vals.length - 1 ? PAL.accent : PAL.rule;
            const btd = btr.insertCell();
            btd.setAttribute('width', barW); btd.setAttribute('valign', 'bottom');
            btd.setAttribute('style', `width:${barW};padding:0 ${bi < vals.length - 1 ? '3px' : '0'} 0 0;vertical-align:bottom`);
            const col = document.createElement('table');
            col.setAttribute('width', '100%'); col.setAttribute('cellpadding', '0'); col.setAttribute('cellspacing', '0');
            col.setAttribute('style', 'width:100%;border-collapse:collapse;margin:0');
            const ctd = col.insertRow().insertCell();
            ctd.setAttribute('bgcolor', fill);
            ctd.setAttribute('style', `background-color:${fill};height:${hPx}px;line-height:${hPx}px;font-size:1px;mso-line-height-rule:exactly;padding:0`);
            ctd.innerHTML = '&nbsp;';
            btd.append(col);
          });
          tdB.append(bt);
          const tdV = tr.insertCell();
          tdV.setAttribute('width', '24%'); tdV.setAttribute('valign', 'middle'); tdV.setAttribute('align', 'right');
          tdV.setAttribute('style', `width:24%;padding:0 0 ${padB} 0;text-align:right;vertical-align:middle`);
          tdV.innerHTML =
            `<span style="color:${PAL.text};font-family:${bodyFont};font-size:13px;font-weight:700">${latest}</span>` +
            (delta ? ` <span style="color:${deltaColor};font-family:${bodyFont};font-size:12px;font-weight:700">${delta}</span>` : '');
        });
        cell.append(tbl);
        box.replaceWith(card);
        card.before(spacer('10px'));
        card.after(spacer('12px'));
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
      // Multi-column layout (:::: columns / ::: column): percentage-width table row (works in OWA + Word)
      root.querySelectorAll('.columns').forEach((wrap) => {
        const cols = [...wrap.children].filter((c) => c.classList.contains('column'));
        if (cols.length < 2) return;
        const t = document.createElement('table');
        t.setAttribute('width', '100%'); t.setAttribute('cellpadding', '0'); t.setAttribute('cellspacing', '0');
        t.setAttribute('style', 'width:100%;border-collapse:collapse;margin:0');
        const tr = t.insertRow();
        const colW = Math.floor((100 - 3 * (cols.length - 1)) / cols.length);
        const gapW = `${((100 - colW * cols.length) / (cols.length - 1)).toFixed(1)}%`;
        cols.forEach((col, i) => {
          if (i) {
            const gap = tr.insertCell();
            gap.setAttribute('width', gapW);
            gap.setAttribute('style', `width:${gapW};font-size:1px`);
            gap.innerHTML = '&nbsp;';
          }
          const td = tr.insertCell();
          td.setAttribute('width', `${colW}%`); td.setAttribute('valign', 'top');
          td.setAttribute('style', `width:${colW}%;vertical-align:top;padding:0`);
          td.append(...col.childNodes);
        });
        wrap.replaceWith(t);
        t.before(spacer('8px'));
        t.after(spacer('10px'));
      });
      const maxPreLineLen = Math.max(0, ...[...root.querySelectorAll('pre')].flatMap((p) =>
        (p.textContent || '').split('\n').map((l) => l.length)));
      // HTML5 & RoosterJS-unsafe tags → div / span (Word doesn't know HTML5; RoosterJS treats <kbd> as block)
      root.querySelectorAll('figure, figcaption, header, footer, section, article, aside, main, nav, details, summary, mark, time, kbd').forEach((e) => {
        const d = document.createElement(/^(MARK|TIME|KBD)$/.test(e.tagName) ? 'span' : 'div');
        d.setAttribute('style', e.getAttribute('style') || '');
        d.append(...e.childNodes);
        e.replaceWith(d);
      });
      root.querySelectorAll('table:not([cellpadding])').forEach((t) => { t.setAttribute('cellpadding', '6'); t.setAttribute('cellspacing', '0'); });
      root.querySelectorAll('.doc').forEach((m) => { if (!m.children.length) m.remove(); });   // theme marker, now inlined
      for (const el of [root, ...root.querySelectorAll('*')]) {
        for (const a of [...el.attributes]) if (/^(class|id|data-|aria-|role$)/.test(a.name)) el.removeAttribute(a.name);
      }
      root.style.maxWidth = 'none';
      root.style.padding = '0';
      // full reading-pane width, like a normal Outlook mail (no newsletter column cap)
      const html = '<table width="100%" cellpadding="0" cellspacing="0" style="width:100%;border-collapse:collapse">' +
        `<tr><td><div style="${root.getAttribute('style').replace(/"/g, "'")}">${root.innerHTML}</div></td></tr></table>`
        .replace(/(\d+\.\d+)px/g, (_, n) => Math.round(+n) + 'px')
        .replace(/rgba?\([\d., ]+\)/g, hex);
      return { html, text, evalStats: { imagesOptimized, bytesSaved, maxPreLineLen } };
    }, shots);

    // Word markers: Outlook on the web / new Outlook strip color, size and font from pasted HTML
    // unless it comes from Word (seen 2026-12-03: title band went black-on-navy, all text Calibri 12pt)
    const doc = '<!DOCTYPE html><html xmlns:o="urn:schemas-microsoft-com:office:office" ' +
      'xmlns:w="urn:schemas-microsoft-com:office:word" xmlns="http://www.w3.org/TR/REC-html40"><head><meta charset="utf-8">' +
      '<meta name="ProgId" content="Word.Document"><meta name="viewport" content="width=device-width"></head>' +
      `<body style="margin:0;padding:16px;background:#ffffff">${html}</body></html>`;
    writeFileSync(out + '.email.html', doc);

    // 3. self-check: anything clients drop; caniemail lint (doiuse-email) when --lint is set
    const cidHtml = doc.replace(/data:image\/(png|jpeg);base64,[A-Za-z0-9+/=]+/g, 'cid:img@mdo');   // as the .eml has it
    const htmlCidBytes = Buffer.byteLength(cidHtml, 'utf8');
    for (const [re, why] of [[/<svg/g, 'SVG'], [/<style/g, '<style>'], [/<[^>]*\sclass=/g, 'class='], [/<script/g, '<script>'],
      [/rgba?\(/g, 'rgb() color'], [/var\(--/g, 'CSS variable']]) {
      const n = (cidHtml.match(re) || []).length;
      if (n) warn(`${n}x ${why} left in the output`);
    }
    if (lint) {
      if (htmlCidBytes > 102400) {
        warn(`HTML is ${(htmlCidBytes / 1024).toFixed(1)} KB (> 102 KB Gmail clip threshold)`);
      }
      try {
        const doIUseEmail = await getDoIUseEmail();
        for (const c of ['outlook.windows', 'outlook.macos', 'gmail.desktop-webmail']) {
          for (const e of new Set(doIUseEmail(cidHtml, { emailClients: [c] }).errors || [])) warn(e);
        }
      } catch (e) {
        warn(`caniemail lint skipped (${e.code || e.message})`);
      }
    }
    return { subject, text, warnings, stats: { ...evalStats, htmlCidBytes } };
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
