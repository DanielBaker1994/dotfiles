// email.mjs — built page.html → email-safe OUT.email.html (mdgen.py email; it writes the .eml).
//   node email.mjs NODE_DIR page.html OUT     stdout: {"subject", "text"}   stderr: warnings
// Inline styles only (no <style>/<script>/SVG/classes), diagrams/math → PNG,
// colored blocks → 1-cell tables (Outlook's Word engine). Warnings → stderr.
import { writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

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
    if (s.parentElement.closest('svg')) return;
    s.setAttribute('data-shot', i);
    if (/^inline/.test(getComputedStyle(s.parentElement).display)) s.setAttribute('data-inline', '');   // inline math
  });
  return document.title;
});
const shots = {};
for (const el of await page.$$('[data-shot]')) {
  const box = await el.boundingBox();
  if (!box || box.width < 1) continue;
  const id = await el.evaluate((e) => e.getAttribute('data-shot'));
  shots[id] = { b64: await el.screenshot({ encoding: 'base64' }), w: Math.round(box.width), h: Math.round(box.height),
                inline: await el.evaluate((e) => e.hasAttribute('data-inline')) };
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
  root.querySelectorAll('.task-box').forEach((b) => b.replaceWith(b.classList.contains('done') ? '☑ ' : '☐ '));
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
    const text = blockish && `color:${cs.color};font-family:${fontFix(cs.fontFamily).replace(/"/g, "'")};` +
      `font-size:${cs.fontSize};font-weight:${cs.fontWeight}` + (cs.fontStyle === 'italic' ? ';font-style:italic' : '');
    styles.set(el, { decl: decl.join(';'), bg: cs.backgroundColor, block: cs.display === 'block', text,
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
  for (const [el, { text }] of styles) {
    if (!text || !el.isConnected || el.closest('pre')) continue;   // <pre>: Word keeps its lines only unwrapped
    let run = [];
    const flush = () => {
      if (run.some((n) => n.nodeType === 1 || n.textContent.trim())) {
        const span = document.createElement('span');
        span.setAttribute('style', text);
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
  return '<table width="100%" cellpadding="0" cellspacing="0" style="width:100%;max-width:720px;border-collapse:collapse">' +
    `<tr><td><div style="${root.getAttribute('style').replace(/"/g, "'")}">${root.innerHTML}</div></td></tr></table>`
    .replace(/(\d+\.\d+)px/g, (_, n) => Math.round(+n) + 'px')
    .replace(/rgba?\([\d., ]+\)/g, hex);
}, shots);
await browser.close();

// Word markers: Outlook on the web / new Outlook strip color, size and font from pasted HTML
// unless it comes from Word (seen 2026-12-03: title band went black-on-navy, all text Calibri 12pt)
const doc = '<!DOCTYPE html><html xmlns:o="urn:schemas-microsoft-com:office:office" ' +
  'xmlns:w="urn:schemas-microsoft-com:office:word" xmlns="http://www.w3.org/TR/REC-html40"><head><meta charset="utf-8">' +
  '<meta name="ProgId" content="Word.Document"><meta name="viewport" content="width=device-width"></head>' +
  `<body style="margin:0;padding:16px;background:#ffffff">${html}</body></html>`;
writeFileSync(OUT + '.email.html', doc);

// 3. subject + plain-text part for mdgen.py, which writes the .eml (Python's email package)
process.stdout.write(JSON.stringify({ subject, text }));
const cidHtml = doc.replace(/data:image\/png;base64,[A-Za-z0-9+/=]+/g, 'cid:img@mdo');   // as the .eml has it

// 4. self-check: anything clients drop, then caniemail data (doiuse-email) per client
const warn = (m) => process.stderr.write(`email: ${m}\n`);
for (const [re, why] of [[/<svg/g, 'SVG'], [/<style/g, '<style>'], [/<[^>]*\sclass=/g, 'class='], [/<script/g, '<script>'],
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
