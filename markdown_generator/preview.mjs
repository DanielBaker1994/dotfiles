// preview.mjs — local Outlook rendering harness for mdgen email.
//   node preview.mjs NODE_DIR EMAIL_HTML EML_HTML PLAIN_TXT OUT_DIR [--slice N]
//
// Renders four views of the generated email in headless Chrome:
//   1. Outlook Web / New Outlook — pasted through Microsoft's real RoosterJS PastePlugin
//   2. Classic Outlook (Word)    — strips CSS/HTML that Word's HTML engine drops
//   3. Raw .eml (CID-resolved)   — exact .eml HTML with cid: parts unpacked (Apple Mail / Mac)
//   4. Outlook Dark Mode         — simulates Outlook Web's surface/text inversion (images kept)
//
// Writes side-by-side PNG slices (compare-NN.png, dark-NN.png), post-paste HTML, and audit.json.
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const [, , NODE_DIR, EMAIL_HTML_PATH, EML_HTML_PATH, PLAIN_TXT_PATH, OUT_DIR, ...rest] = process.argv;
const sliceIdx = rest.indexOf('--slice');
const SLICE_H = sliceIdx >= 0 ? Math.max(400, parseInt(rest[sliceIdx + 1], 10) || 1100) : 1100;

const req = createRequire(join(NODE_DIR, 'package.json'));
const load = (spec) => import(pathToFileURL(req.resolve(spec)).href);
const { default: puppeteer } = await load('puppeteer');
const ROOSTER_BUNDLE = join(NODE_DIR, 'node_modules/roosterjs/dist/rooster-min.js');
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const CHROME_ARGS = [
  '--no-first-run', '--no-default-browser-check', '--disable-extensions',
  '--disable-background-networking', '--disable-sync', '--disable-default-apps', '--mute-audio',
];

mkdirSync(OUT_DIR, { recursive: true });
const emailHtml = readFileSync(EMAIL_HTML_PATH, 'utf8');
const emlHtml = readFileSync(EML_HTML_PATH, 'utf8');
const plainText = readFileSync(PLAIN_TXT_PATH, 'utf8');

async function runCaniemail(html) {
  const out = {};
  try {
    const m = await load('doiuse-email');
    const doIUseEmail = m.doIUseEmail || m.default.doIUseEmail;
    const cidHtml = html.replace(/data:image\/(png|jpeg);base64,[A-Za-z0-9+/=]+/g, 'cid:img@mdo');
    for (const client of ['outlook.windows', 'outlook.macos', 'outlook.ios', 'gmail.desktop-webmail']) {
      try {
        const res = doIUseEmail(cidHtml, { emailClients: [client] });
        out[client] = [...new Set(res.errors || [])];
      } catch (e) {
        out[client] = [`(client check unavailable: ${e.message})`];
      }
    }
  } catch (e) {
    out.error = String(e.message || e);
  }
  return out;
}

const browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: CHROME_ARGS });
try {
  // ── 1. Run Microsoft's real RoosterJS PastePlugin on EMAIL_HTML ────────────
  const rPage = await browser.newPage();
  await rPage.setViewport({ width: 780, height: 1000, deviceScaleFactor: 2 });
  await rPage.setContent(`<!DOCTYPE html><html><head><meta charset="utf-8"><style>
    body { margin: 0; padding: 16px; background: #ffffff; font-family: Aptos, Calibri, "Segoe UI", Helvetica, Arial, sans-serif; font-size: 12pt; color: #000000; }
    #editor { min-height: 200px; outline: none; }
  </style></head><body><div id="editor" contenteditable="true"></div></body></html>`);
  await rPage.addScriptTag({ path: ROOSTER_BUNDLE });

  const roosterResult = await rPage.evaluate(async (rawHtml, text) => {
    const host = document.getElementById('editor');
    let beforePasteInfo = null;
    const spyPlugin = {
      getName: () => 'AuditSpy',
      initialize: () => {},
      dispose: () => {},
      onPluginEvent: (ev) => {
        if (ev.eventType === 'beforePaste') {
          const attrs = ev.htmlAttributes || {};
          const isWord = attrs['xmlns:w'] === 'urn:schemas-microsoft-com:office:word' || attrs.ProgId === 'Word.Document';
          beforePasteInfo = {
            pasteType: ev.pasteType,
            pasteSource: ev.pasteSource || (isWord ? 'WordDesktop' : 'Default'),
            htmlAttributes: attrs,
          };
        }
      },
    };
    const editor = window.roosterjs.createEditor(host, [spyPlugin]);
    editor.focus();
    window.roosterjs.paste(editor, {
      types: ['text/html', 'text/plain'],
      text,
      rawHtml,
      image: null,
    });
    const imgs = [...host.querySelectorAll('img')];
    await Promise.all(imgs.map((i) => i.decode().catch(() => {})));
    // Snapshot DOM stats after RoosterJS ContentModel round-trip
    const pastedHtml = host.innerHTML;
    const pres = [...host.querySelectorAll('pre')];
    const brokenImgs = imgs.filter((i) => !i.complete || i.naturalWidth === 0).length;
    const zeroSizeImgs = imgs.filter((i) => i.getBoundingClientRect().width < 1).length;
    const preNewlines = pres.map((p) => (p.innerText || p.textContent || '').split('\n').length - 1);
    const tables = host.querySelectorAll('table').length;
    const spansWithColor = [...host.querySelectorAll('span')].filter((s) => s.style.color).length;
    const headings = [...host.querySelectorAll('h1,h2,h3,h4,h5,h6')].map((h) => {
      const s = h.querySelector('span');
      const cs = getComputedStyle(s || h);
      return { tag: h.tagName, text: h.textContent.trim().slice(0, 40), color: cs.color, fontSize: cs.fontSize };
    });
    return {
      pastedHtml,
      beforePasteInfo,
      stats: {
        imgCount: imgs.length,
        brokenImgs,
        zeroSizeImgs,
        preCount: pres.length,
        preNewlines,
        tables,
        spansWithColor,
        headingsSample: headings.slice(0, 8),
      },
    };
  }, emailHtml, plainText);

  // Measure input stats for before/after diff
  const inPage = await browser.newPage();
  await inPage.setViewport({ width: 780, height: 1000, deviceScaleFactor: 2 });
  await inPage.setContent(emlHtml, { waitUntil: 'load' });
  const inputStats = await inPage.evaluate(() => {
    const imgs = [...document.querySelectorAll('img')];
    const pres = [...document.querySelectorAll('pre')];
    return {
      imgCount: imgs.length,
      imgMissingWidth: imgs.filter((i) => !i.hasAttribute('width')).length,
      preCount: pres.length,
      preNewlines: pres.map((p) => (p.innerText || p.textContent || '').split('\n').length - 1),
      tables: document.querySelectorAll('table').length,
      spansWithColor: [...document.querySelectorAll('span')].filter((s) => s.style.color).length,
    };
  });
  await inPage.close();

  // ── 2. Build Classic Outlook (Word Engine) simulated HTML ──────────────────
  const wPage = await browser.newPage();
  await wPage.setViewport({ width: 780, height: 1000, deviceScaleFactor: 2 });
  await wPage.setContent(emlHtml, { waitUntil: 'load' });
  const wordResult = await wPage.evaluate(() => {
    const dropped = {};
    const bump = (k) => { dropped[k] = (dropped[k] || 0) + 1; };
    const BLOCK_TEXT_DROP = new Set(['DIV', 'P', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'TD', 'TH', 'LI', 'BLOCKQUOTE']);
    const PAD_BG_DROP = new Set(['DIV', 'P', 'PRE', 'BLOCKQUOTE', 'SECTION', 'ARTICLE']);
    for (const el of [...document.body.querySelectorAll('*')]) {
      const tag = el.tagName;
      const st = el.style;
      // Word drops border-radius, box-shadow, opacity, flex/grid
      for (const prop of ['border-radius', 'border-top-left-radius', 'border-top-right-radius',
        'border-bottom-left-radius', 'border-bottom-right-radius', 'box-shadow', 'opacity']) {
        if (st.getPropertyValue(prop)) { st.removeProperty(prop); bump(prop); }
      }
      if (/flex|grid/i.test(st.display)) { st.display = 'block'; bump('display:flex/grid'); }
      // Word drops max-width on everything (tables honor width=, imgs honor width= attr)
      if (st.maxWidth && tag !== 'TABLE') { st.removeProperty('max-width'); bump('max-width(non-table)'); }
      if (tag === 'IMG') {
        if (st.maxWidth) { st.removeProperty('max-width'); bump('img:max-width'); }
        if (st.verticalAlign) { st.removeProperty('vertical-align'); bump('img:vertical-align'); }
        st.backgroundColor = '#ffffff';   // Outlook flattens transparent PNGs onto white on paste/Word
        if (el.hasAttribute('width')) {
          st.width = el.getAttribute('width') + 'px';
          if (el.hasAttribute('height')) st.height = el.getAttribute('height') + 'px';
        }
      }
      // Word drops padding and background on div/p/pre (only keeps on td/table)
      if (PAD_BG_DROP.has(tag)) {
        for (const p of ['padding', 'padding-top', 'padding-right', 'padding-bottom', 'padding-left', 'background-color', 'background']) {
          if (st.getPropertyValue(p)) { st.removeProperty(p); bump(`${tag.toLowerCase()}:${p}`); }
        }
      }
      // Word ignores margin-top/bottom on tables
      if (tag === 'TABLE') {
        for (const p of ['margin-top', 'margin-bottom']) {
          if (st.getPropertyValue(p) && st.getPropertyValue(p) !== '0px') { st.removeProperty(p); bump('table:margin'); }
        }
      }
      // Word drops border/padding on inline spans & code
      if (tag === 'SPAN' || tag === 'CODE') {
        for (const p of ['padding', 'padding-top', 'padding-right', 'padding-bottom', 'padding-left',
          'border', 'border-top', 'border-right', 'border-bottom', 'border-left']) {
          if (st.getPropertyValue(p)) { st.removeProperty(p); bump(`inline:${p}`); }
        }
      }
      // Word overrides color/font/size on block elements unless carried on an inner <span>
      if (BLOCK_TEXT_DROP.has(tag) && !el.closest('pre')) {
        for (const p of ['color', 'font-family', 'font-size', 'font-weight']) {
          if (st.getPropertyValue(p)) { st.removeProperty(p); bump(`block:${p}`); }
        }
      }
      // Word ignores list-style: none on <ul>
      if (tag === 'UL' && st.listStyleType === 'none') {
        st.listStyleType = 'disc';
        bump('ul:list-style-none');
      }
    }
    // Apply Word's default Normal style (Calibri 11pt black) on body
    document.body.style.fontFamily = 'Calibri, Arial, sans-serif';
    document.body.style.fontSize = '11pt';
    document.body.style.color = '#000000';
    return { html: document.body.innerHTML, dropped };
  });
  await wPage.close();

  // ── 3. Build Outlook Dark Mode simulated HTML (from RoosterJS pasted DOM) ──
  const dPage = await browser.newPage();
  await dPage.setViewport({ width: 780, height: 1000, deviceScaleFactor: 2 });
  await dPage.setContent(`<!DOCTYPE html><html><head><meta charset="utf-8"><style>
    body { margin: 0; padding: 16px; background: #1b1a19; color: #e1dfdd; font-family: Aptos, Calibri, "Segoe UI", Helvetica, Arial, sans-serif; font-size: 12pt; }
  </style></head><body>${roosterResult.pastedHtml}</body></html>`, { waitUntil: 'load' });
  const darkHtml = await dPage.evaluate(() => {
    // Approximate Outlook Web's perceptual luminance flip (keeps images untouched!)
    const parseRgb = (s) => {
      const m = s && s.match(/rgba?\((\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?\)/);
      if (!m) return null;
      return { r: +m[1], g: +m[2], b: +m[3], a: m[4] === undefined ? 1 : +m[4] };
    };
    const lum = ({ r, g, b }) => (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
    const toHex = (r, g, b) => '#' + [r, g, b].map((v) => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, '0')).join('');
    const invertBg = (c) => {
      const l = lum(c);
      if (l > 0.82) {
        // Light surface → dark charcoal tint preserving subtle hue
        const f = 0.14 + (1 - l) * 0.45;
        return toHex(27 + (c.r - 235) * 0.35 + f * 30, 26 + (c.g - 235) * 0.35 + f * 30, 25 + (c.b - 235) * 0.35 + f * 35);
      }
      return null;
    };
    const invertFg = (c) => {
      const l = lum(c);
      if (l < 0.45) {
        // Dark text → lightened readable text preserving hue
        const boost = 0.72;
        return toHex(c.r + (255 - c.r) * boost, c.g + (255 - c.g) * boost, c.b + (255 - c.b) * boost);
      }
      return null;
    };
    for (const el of [...document.body.querySelectorAll('*')]) {
      const cs = getComputedStyle(el);
      const bg = parseRgb(cs.backgroundColor);
      if (bg && bg.a > 0.1) {
        const nb = invertBg(bg);
        if (nb) {
          el.style.backgroundColor = nb;
          if (el.hasAttribute('bgcolor')) el.setAttribute('bgcolor', nb);
        }
      }
      // Keep light text on dark accent banners (e.g. white text on navy title bar)
      const parentBg = parseRgb(getComputedStyle(el).backgroundColor);
      const onDarkSolid = parentBg && parentBg.a > 0.5 && lum(parentBg) < 0.35;
      const fg = parseRgb(cs.color);
      if (fg && !onDarkSolid) {
        const nf = invertFg(fg);
        if (nf) el.style.color = nf;
      }
    }
    return document.body.innerHTML;
  });
  await dPage.close();
  await rPage.close();

  writeFileSync(join(OUT_DIR, 'outlook-web.html'), roosterResult.pastedHtml);
  writeFileSync(join(OUT_DIR, 'outlook-word.html'), wordResult.html);

  // ── 4. Render crisp 2-column side-by-side comparison sheets ────────────────
  async function renderPair(leftTitle, leftHtml, leftBg, rightTitle, rightHtml, rightBg, prefix) {
    const p = await browser.newPage();
    const colW = 740, gap = 20, pad = 16;
    const totalW = colW * 2 + gap + pad * 2;
    await p.setViewport({ width: totalW, height: SLICE_H, deviceScaleFactor: 1 });
    await p.setContent(`<!DOCTYPE html><html><head><meta charset="utf-8"><style>
      * { box-sizing: border-box; }
      body { margin: 0; padding: ${pad}px; background: #e5e7eb; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }
      .grid { display: flex; gap: ${gap}px; align-items: flex-start; }
      .col { width: ${colW}px; flex: 0 0 ${colW}px; border: 1px solid #cbd5e1; border-radius: 6px; overflow: hidden; background: #ffffff; }
      .bar { padding: 8px 14px; font-size: 13px; font-weight: 700; letter-spacing: .02em; background: #1e293b; color: #f8fafc; border-bottom: 1px solid #334155; }
      .pane { padding: 16px; min-height: 200px; }
      .pane.left { background: ${leftBg}; color: ${leftBg === '#1b1a19' ? '#e1dfdd' : '#000000'}; font-family: Aptos, Calibri, "Segoe UI", Helvetica, Arial, sans-serif; font-size: 12pt; }
      .pane.right { background: ${rightBg}; color: ${rightBg === '#1b1a19' ? '#e1dfdd' : '#000000'}; font-family: Calibri, Arial, sans-serif; font-size: 11pt; }
    </style></head><body>
      <div class="grid">
        <div class="col"><div class="bar">${leftTitle}</div><div class="pane left">${leftHtml}</div></div>
        <div class="col"><div class="bar">${rightTitle}</div><div class="pane right">${rightHtml}</div></div>
      </div>
    </body></html>`, { waitUntil: 'load' });
    await p.evaluate(() => document.fonts.ready);
    const fullH = await p.evaluate(() => Math.ceil(document.documentElement.scrollHeight));
    const files = [];
    for (let y = 0, idx = 1; y < fullH; y += SLICE_H, idx++) {
      const h = Math.min(SLICE_H, fullH - y);
      const name = `${prefix}-${String(idx).padStart(2, '0')}.png`;
      await p.screenshot({ path: join(OUT_DIR, name), clip: { x: 0, y, width: totalW, height: h } });
      files.push(name);
    }
    await p.close();
    return { fullH, files };
  }

  const emlBodyMatch = emlHtml.match(/<body[^>]*>([\s\S]*)<\/body>/i);
  const emlBody = emlBodyMatch ? emlBodyMatch[1] : emlHtml;

  const mainShots = await renderPair(
    'Outlook Web / New Outlook (Real RoosterJS Paste)', roosterResult.pastedHtml, '#ffffff',
    'Classic Outlook (Word HTML Engine Simulator)', wordResult.html, '#ffffff',
    'compare'
  );
  const darkShots = await renderPair(
    'Raw .eml (CID-resolved / Apple Mail / Mac)', emlBody, '#ffffff',
    'Outlook Dark Mode Simulator (RoosterJS + Inversion)', darkHtml, '#1b1a19',
    'dark'
  );

  const caniemail = await runCaniemail(emailHtml);
  const cidStripped = emailHtml.replace(/data:image\/(png|jpeg);base64,[A-Za-z0-9+/=]+/g, 'cid:img@mdo');
  const htmlCidBytes = Buffer.byteLength(cidStripped, 'utf8');
  const maxPreLineLen = Math.max(0, ...[...emailHtml.matchAll(/<pre[^>]*>([\s\S]*?)<\/pre>/gi)].flatMap((m) =>
    m[1].replace(/<[^>]+>/g, '').split('\n').map((l) => l.length)));
  const audit = {
    input: inputStats,
    metrics: {
      htmlCidBytes,
      gmailClipRisk: htmlCidBytes > 102400,
      maxPreLineLen,
      wideCodeRisk: maxPreLineLen > 95,
      plainTextLen: plainText.length,
      plainTextUrls: (plainText.match(/https?:\/\/\S+/g) || []).length,
    },
    rooster: {
      pasteSource: roosterResult.beforePasteInfo?.pasteSource,
      pasteType: roosterResult.beforePasteInfo?.pasteType,
      ...roosterResult.stats,
      imagesLost: Math.max(0, inputStats.imgCount - roosterResult.stats.imgCount),
      preNewlinesPreserved: JSON.stringify(inputStats.preNewlines) === JSON.stringify(roosterResult.stats.preNewlines),
    },
    word: { dropped: wordResult.dropped },
    caniemail,
    slices: { compare: mainShots.files, dark: darkShots.files },
  };
  writeFileSync(join(OUT_DIR, 'audit.json'), JSON.stringify(audit, null, 2) + '\n');
  process.stdout.write(JSON.stringify(audit) + '\n');
} finally {
  await browser.close();
}
