// email.mjs — built OUT.html → email-safe OUT.email.html + OUT.eml (EXTERNAL_BUILD_EMAIL).
//   node email.mjs NODE_DIR OUT.html OUT
// Inline styles only (no <style>/<script>/SVG/classes), diagrams/math → PNG,
// colored blocks → 1-cell tables (Outlook's Word engine). Warnings → stderr.
import { writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { randomBytes } from 'node:crypto';

const [NODE_DIR, SRC, OUT] = process.argv.slice(2);
const req = createRequire(join(NODE_DIR, 'package.json'));
const load = (spec) => import(pathToFileURL(req.resolve(spec)).href);
const { default: puppeteer } = await load('puppeteer');
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

const browser = await puppeteer.launch({ executablePath: CHROME, headless: true });
const page = await browser.newPage();
await page.setViewport({ width: 760, height: 1000, deviceScaleFactor: 2 });
await page.goto(pathToFileURL(SRC).href, { waitUntil: 'load' });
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
await page.addStyleTag({ path: new URL('targets/email.css', import.meta.url).pathname });

// 1. screen-only UI out; top-level <svg> (mermaid, dot, d2, math) marked for screenshots
const subject = await page.evaluate(() => {
  document.querySelectorAll('pre a[href^="#cb"], script, .copy-btn, .anchor, #TOC, nav, .pagebreak')
    .forEach((e) => e.remove());
  document.querySelectorAll('.codeblock').forEach((w) => w.replaceWith(...w.childNodes));
  document.querySelectorAll('svg').forEach((s, i) => {
    if (!s.parentElement.closest('svg')) s.setAttribute('data-shot', i);
  });
  return document.title;
});
const shots = {};
for (const el of await page.$$('[data-shot]')) {
  const box = await el.boundingBox();
  if (!box || box.width < 1) continue;
  const id = await el.evaluate((e) => e.getAttribute('data-shot'));
  shots[id] = { b64: await el.screenshot({ encoding: 'base64' }), w: Math.round(box.width), h: Math.round(box.height) };
}
const text = await page.evaluate(() => document.body.innerText);

// 2. inline computed styles, ::before/::after → real text, colored blocks → tables
const html = await page.evaluate((shots) => {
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
    const [r, g, b, a = 1] = c.match(/[\d.]+/g).map(Number);
    return '#' + [r, g, b].map((v) => Math.round(255 - a * (255 - v)).toString(16).padStart(2, '0')).join('');
  };

  const root = document.body;
  root.querySelectorAll('.task-box').forEach((b) => b.replaceWith(b.classList.contains('done') ? '☑ ' : '☐ '));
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
  // read every computed style before changing anything (mutations shift the cascade)
  const styles = new Map();
  for (const el of [root, ...root.querySelectorAll('*')]) {
    if (el.closest('[data-shot]') && !el.hasAttribute('data-shot')) continue;
    const cs = getComputedStyle(el), pcs = el.parentElement && getComputedStyle(el.parentElement);
    const decl = [];
    for (const p of PROPS) {
      let v = cs.getPropertyValue(p);
      if (INHERITED.has(p) && pcs && el !== root && pcs.getPropertyValue(p) === v) continue;
      if (!INHERITED.has(p) && SKIP.test(v)) continue;
      if (p.startsWith('border-') && / 0px |^0px/.test(v)) continue;
      if (p === 'font-family') v = fontFix(v);
      if (p === 'line-height') decl.push('mso-line-height-rule:exactly');
      decl.push(`${p}:${v.replace(/"/g, "'")}`);
    }
    styles.set(el, { decl: decl.join(';'), bg: cs.backgroundColor, block: cs.display === 'block' });
  }
  for (const [el, { decl }] of styles) decl ? el.setAttribute('style', decl) : el.removeAttribute('style');
  for (const el of root.querySelectorAll('[data-shot]')) {
    const s = shots[el.getAttribute('data-shot')];
    if (!s) { el.remove(); continue; }
    const img = document.createElement('img');
    img.src = 'data:image/png;base64,' + s.b64;
    img.width = s.w; img.height = s.h; img.alt = 'diagram';
    img.style.cssText = `display:block;width:${s.w}px;max-width:100%;height:auto;border:0`;
    el.replaceWith(img);
  }
  // Word engine ignores padding/background on div/pre: outermost colored block → 1-cell table
  for (const [el, { bg, block }] of styles) {
    if (!el.isConnected || !block || el === root || el.parentElement.closest('[data-wrapped]')) continue;
    const hasBg = bg && bg !== 'rgba(0, 0, 0, 0)';
    if (!hasBg && !/border-left:[1-9]/.test(el.getAttribute('style') || '')) continue;
    const t = document.createElement('table');
    t.setAttribute('width', '100%'); t.setAttribute('cellpadding', '0'); t.setAttribute('cellspacing', '0');
    t.style.cssText = 'border-collapse:collapse;margin:12px 0';
    const td = t.insertRow().insertCell();
    if (hasBg) td.setAttribute('bgcolor', hex(bg));
    td.setAttribute('style', el.getAttribute('style'));
    td.setAttribute('data-wrapped', '');
    el.style.cssText = el.tagName === 'PRE' ? `margin:0;font-family:${MONO};font-size:13px` : 'margin:0';
    el.replaceWith(t);
    td.append(el);
  }
  // HTML5 sectioning tags → div (unknown to the Word engine)
  root.querySelectorAll('figure, figcaption, header, footer, section, article, aside, main, nav').forEach((e) => {
    const d = document.createElement('div');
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
  return `<div style="${root.getAttribute('style').replace(/"/g, "'")}">${root.innerHTML}</div>`
    .replace(/(\d+\.\d+)px/g, (_, n) => Math.round(+n) + 'px')
    .replace(/rgba?\([\d., ]+\)/g, hex);
}, shots);
await browser.close();

const doc = '<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"></head>' +
  `<body style="margin:0;padding:16px;background:#ffffff">${html}</body></html>`;
writeFileSync(OUT + '.email.html', doc);

// 3. .eml = alternative(text/plain, related(html, PNGs as cid: parts — what Outlook itself sends)).
// X-Unsent: 1 opens it as a draft in classic Outlook (new Outlook / Mac: unreliable).
const parts = [];
const cidHtml = doc.replace(/data:image\/png;base64,([A-Za-z0-9+/=]+)/g, (_, b64) => {
  parts.push({ cid: `img${parts.length + 1}@mdo`, b64 });
  return 'cid:' + parts.at(-1).cid;
});
const b = 'mdo-' + randomBytes(8).toString('hex'), alt = b + '-alt';
const wrap = (s) => s.replace(/.{1,76}/g, '$&\r\n');
const b64 = (s) => wrap(Buffer.from(s).toString('base64'));
let eml = `X-Unsent: 1\r\nSubject: =?utf-8?B?${Buffer.from(subject).toString('base64')}?=\r\nMIME-Version: 1.0\r\n` +
  `Content-Type: multipart/alternative; boundary="${alt}"\r\n\r\n` +
  `--${alt}\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n${b64(text)}` +
  `--${alt}\r\nContent-Type: multipart/related; boundary="${b}"\r\n\r\n` +
  `--${b}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n${b64(cidHtml)}`;
for (const p of parts) {
  eml += `--${b}\r\nContent-Type: image/png\r\nContent-Transfer-Encoding: base64\r\nContent-ID: <${p.cid}>\r\n` +
    `Content-Disposition: inline; filename="${p.cid.split('@')[0]}.png"\r\n\r\n${wrap(p.b64)}`;
}
writeFileSync(OUT + '.eml', eml + `--${b}--\r\n--${alt}--\r\n`);

// 4. self-check: anything clients drop, then caniemail data (doiuse-email) per client
const warn = (m) => process.stderr.write(`email: ${m}\n`);
for (const [re, why] of [[/<svg/g, 'SVG'], [/<style/g, '<style>'], [/\bclass=/g, 'class='], [/<script/g, '<script>'],
  [/rgba?\(/g, 'rgb() color'], [/var\(--/g, 'CSS variable']]) {
  const n = (cidHtml.match(re) || []).length;
  if (n) warn(`${n}x ${why} left in the output`);
}
try {
  const m = await load('doiuse-email');   // resolves to the CommonJS build
  const doIUseEmail = m.doIUseEmail || m.default.doIUseEmail;
  for (const c of ['outlook.windows', 'outlook.macos', 'gmail.desktop-webmail']) {
    for (const e of new Set(doIUseEmail(cidHtml, { emailClients: [c] }).errors || [])) warn(e);
  }
} catch (e) {
  warn(`caniemail lint skipped (${e.code || e.message})`);
}
