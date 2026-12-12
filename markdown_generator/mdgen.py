#!/usr/bin/env python3
"""mdgen.py: the markdown tool behind nvim <leader>mdo/mde/mdc and the EXTERNAL_BUILD_* shell wrappers.

  mdgen.py build NOTE.md [OUT] [--open html|pdf|none] [--html-only]   → OUT.html (+ OUT.pdf, OUT.png)
  mdgen.py email NOTE.md [OUT] [--open] [--no-clipboard] [--lint]     → OUT.email.html + OUT.eml, clipboard (+ Outlook draft)
  mdgen.py preview NOTE.md [OUT_DIR] [--slice N] [--open]             → Outlook Web (RoosterJS), Classic Word, Raw .eml & Dark Mode PNGs + audit
  mdgen.py confluence NOTE.md [OUT]                                     → OUT.confluence.html (storage format)
                                                                          + OUT.confluence/ attachments + .json
  mdgen.py polish NOTE.md [--lines A-B] [--note TEXT]                Claude in the Rex session "email" rewrites NOTE.md in place
                                                                          (rules: email_agent/CLAUDE.md), prints its reply
  mdgen.py test [--update]                                              regression check (./setup.sh test)
  mdgen.py node | node-check                                            npm install the node helpers / is it done

OUT is a path without extension (default: next to NOTE.md). Exit 0 = done, and anything
on stderr is a warning worth showing; 1 = setup problem; 3 = a tool failed; 4 = polish: the agent
left the file unchanged (its reply on stdout says why).
Standard library only. The markdown work is in the pandoc filters (document.lua,
render.lua, confluence.lua) and the node helpers (render.mjs, email.mjs).
"""
import argparse
import base64
import contextlib
import html
import io
import json
import mimetypes
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from email import message_from_bytes, policy
from email.message import EmailMessage
from html.entities import name2codepoint
from pathlib import Path

GEN = Path(__file__).resolve().parent
DOT = GEN.parent
HOME = Path.home()
CSS = GEN / 'friendly_document_styling.css'
CHROME = Path('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
OUTLOOK = Path('/Applications/Microsoft Outlook.app')
EMAIL_SOCK = Path(f'/tmp/mdgen-email-{os.getuid()}.sock')
NODE_DIR = Path(os.environ.get('MDGEN_NODE_DIR')
                or Path(os.environ.get('XDG_DATA_HOME', HOME / '.local/share')) / 'markdown_generator')
NERDFONT = Path(os.environ.get('NERDFONT_PATH_GLOBAL', HOME / 'Library/Fonts/HackNerdFont-Regular.ttf'))
ASSETS = os.environ.get('ASSET_PICTURES_DIRECTORY_GLOBAL', str(HOME / 'Documents/AssetsScreenshots'))
BREW = {'pdftoppm': 'poppler', 'npm': 'node'}
# gfm = what AI tools and GitHub write (alerts, task lists, footnotes, $math$) + definition
# lists, ::: fenced divs, {.attributes}, image captions. (not +subscript: "~5 min … ~10 min")
READER = 'gfm+definition_lists+fenced_divs+attributes+implicit_figures'


class Fail(Exception):
    def __init__(self, msg, code=3):
        super().__init__(msg)
        self.code = code


def warn(msg):
    print(msg, file=sys.stderr)


def need(*tools):
    for t in tools:
        if not shutil.which(t):
            raise Fail(f'{t} must be installed (brew install {BREW.get(t, t)})', 1)


def with_ext(out, ext):
    return Path(f'{out}{ext}')   # not with_suffix: "notes.v2" must stay "notes.v2.html"


# ── node helpers (render.mjs: mermaid + math; email.mjs) ────────────────────
def node_ok():
    dst = NODE_DIR / 'package.json'
    return dst.exists() and dst.read_bytes() == (GEN / 'package.json').read_bytes() and \
        (NODE_DIR / 'node_modules/@mermaid-js/mermaid-cli').is_dir()


def node_setup(show=False):
    """One-time npm install of package.json into NODE_DIR (~500MB, outside the dotfiles so
    git/rg/lazygit never see it). Reinstalls when package.json changes; uses Chrome.app.
    show=True (./setup.sh): stream npm's output to the terminal as well as the log."""
    src, dst = GEN / 'package.json', NODE_DIR / 'package.json'
    if node_ok():
        return True
    if not shutil.which('npm'):
        warn('markdown: npm not found (brew install node): mermaid, math and email disabled')
        return False
    warn(f'markdown: installing node helpers into {NODE_DIR} (one time, ~1 min)...')
    NODE_DIR.mkdir(parents=True, exist_ok=True)
    shutil.copy(src, dst)
    env = dict(os.environ, **({'PUPPETEER_SKIP_DOWNLOAD': '1'} if CHROME.exists() else {}))
    log = NODE_DIR / 'npm-install.log'   # full npm output; the nvim popup only shows the summary
    cmd = ['npm', 'install', '--no-audit', '--no-fund', '--no-package-lock']
    if show:
        print(f'$ cd {NODE_DIR} && {" ".join(cmd)}', file=sys.stderr)
    with open(log, 'w') as f, subprocess.Popen(cmd, cwd=NODE_DIR, env=env, text=True,
                                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as r:
        for line in r.stdout:
            f.write(line)
            if show:
                sys.stderr.write(line)
    if r.returncode:
        dst.unlink(missing_ok=True)   # so the next build retries
        tail = log.read_text(errors='replace').strip().splitlines()[-15:]
        warn('markdown: npm install failed: mermaid + math disabled for this build\n'
             + '\n'.join(tail) + f'\nFull log: {log}')
        return False
    return True


def maybe_node(src):
    if re.search(r'^ {0,3}(```|~~~)+ *mermaid|\$', src.read_text(errors='replace'), re.M):
        node_setup()


# ── pandoc ───────────────────────────────────────────────────────────────────
def pandoc(src, out, target, resource_dir=None):
    """target: screen (html/pdf), email (light palette), confluence (body only, + confluence.lua)."""
    rdir = resource_dir or src.parent
    args = ['pandoc', '-f', READER, '-t', 'html5', f'--resource-path={rdir}:{ASSETS}:{GEN}',
            '--syntax-highlighting=tango', '-M', f'mdgen-target={target}',
            '--lua-filter', str(GEN / 'document.lua'), '--lua-filter', str(GEN / 'render.lua')]
    if target == 'confluence':
        args += ['--lua-filter', str(GEN / 'confluence.lua')]
    else:
        # one self-contained .html you can send; images found via --resource-path
        args += ['-s', '--embed-resources', '-M', 'document-css=false', '--include-in-header', str(CSS)]
        if target == 'screen':
            args += ['--include-in-header', str(GEN / 'screen.css'),
                     '--include-after-body', str(GEN / 'screen.js')]
    r = subprocess.run(args + ['-o', str(out), str(src)], capture_output=True, text=True)
    if r.returncode:
        raise Fail('pandoc failed:\n' + r.stderr.strip())
    # missing image, bad math, failed diagram: one line per warning (pandoc's own can run
    # to 40 lines of HTTP dump; keep the first line and the status code)
    for w in re.split(r'\n(?=\[(?:WARNING|INFO)\])', r.stderr.strip()):
        if w.strip():
            first = re.sub(r'^\[WARNING\] Scripting warning at [^:]+ column \d+: ', '[WARNING] ', w.splitlines()[0])
            code = re.search(r'statusCode = (\d+)', w)
            warn(first.rstrip(':') + (f' (HTTP {code.group(1)})' if code else ''))


# ── build: html → pdf → png ─────────────────────────────────────────────────
def build(src, out, open_='html', html_only=False):
    need('pandoc', *([] if html_only else ['weasyprint']))
    if not NERDFONT.is_file():
        warn(f'warning: Nerd Font not found ({NERDFONT}): icons will show as boxes')
    maybe_node(src)
    page, pdf = with_ext(out, '.html'), with_ext(out, '.pdf')
    pandoc(src, page, 'screen')
    if open_ == 'html':
        subprocess.run(['open', page])
    if html_only:
        return
    # --pdf-tags: tagged PDF (reflow / paragraph copy in readers)
    r = subprocess.run(['weasyprint', '--pdf-tags', page, pdf], capture_output=True, text=True)
    if r.returncode:
        raise Fail('weasyprint failed:\n' + r.stderr.strip())
    for line in r.stderr.splitlines():   # "Ignored …" chatter and alt-text nits are noise
        if line.startswith('ERROR') and 'Failed to load image' not in line \
                and 'no required alt description' not in line:
            warn(re.sub(r'data:[^",)]{40,}', 'data:…', line.replace('ERROR: ', 'weasyprint: ', 1)))
    if open_ == 'pdf':
        subprocess.run(['open', pdf])
    if not shutil.which('pdftoppm'):
        warn('pdftoppm not found (brew install poppler); skipping PNG')
        return
    # PNG in the background (never adds latency): `mdgen.py _png`, detached
    subprocess.Popen([sys.executable, __file__, '_png', str(pdf), str(with_ext(out, '.png'))],
                     start_new_session=True, stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def pdf_pages(pdf, outdir, dpi):
    subprocess.run(['pdftoppm', '-r', str(dpi), '-png', str(pdf), f'{outdir}/p'], check=True, capture_output=True)
    return sorted(Path(outdir).glob('p-*.png'))


def png(pdf, out_png):
    """ONE png named like the markdown, 200 dpi from the finished PDF: pages stacked (magick)
    or page 1 alone when ImageMagick is missing."""
    with tempfile.TemporaryDirectory() as d:
        pages = pdf_pages(pdf, d, 200)
        if shutil.which('magick'):
            subprocess.run(['magick', *map(str, pages), '-append', str(out_png)], check=True, capture_output=True)
        else:
            shutil.move(pages[0], out_png)


# ── email: email.mjs makes the HTML, Python the .eml + clipboard ───────────
def _unquote(s):
    s = s.strip()
    return s[1:-1] if len(s) >= 2 and s[0] == s[-1] and s[0] in ('"', "'") else s


def email_front_matter(src):
    """Parse optional YAML front matter mail headers: to, cc, bcc, subject, preheader, signature, attach."""
    meta = {'to': [], 'cc': [], 'bcc': [], 'subject': '', 'preheader': '', 'signature': '', 'attach': []}
    SCALARS = ('subject', 'preheader', 'signature')
    lines = src.read_text(errors='replace').splitlines()
    if not lines or lines[0].strip() != '---':
        return meta
    end = next((i for i in range(1, min(len(lines), 120)) if lines[i].strip() in ('---', '...')), None)
    if end is None:
        return meta
    cur = None
    for raw in lines[1:end]:
        if not raw.strip() or raw.lstrip().startswith('#'):
            continue
        m = re.match(r'^([A-Za-z_-]+)\s*:\s*(.*)$', raw)
        if m:
            key = m.group(1).lower()
            val = m.group(2).strip()
            cur = 'attach' if key == 'attachments' else (key if key in meta else None)
            if cur is None or not val:
                continue
            if cur in SCALARS:
                meta[cur] = _unquote(val)
            else:
                if val.startswith('[') and val.endswith(']'):
                    items = [_unquote(x) for x in val[1:-1].split(',') if x.strip()]
                elif cur in ('to', 'cc', 'bcc'):
                    items = [_unquote(x) for x in val.split(',') if x.strip()]
                else:
                    items = [_unquote(val)]
                meta[cur].extend(items)
            cur = None
        elif cur and cur not in SCALARS:
            li = re.match(r'^\s+-\s+(.+)$', raw)
            if li:
                meta[cur].append(_unquote(li.group(1)))
    resolved = []
    for a in meta['attach']:
        p = Path(a).expanduser()
        if not p.is_absolute():
            p = (src.parent / p).resolve()
        if p.is_file():
            resolved.append(p)
        else:
            warn(f'email: attachment not found: {a}')
    meta['attach'] = resolved
    return meta


def resolve_signature(name):
    """Look up a reusable Markdown signature preset in ~/.config/markdown_generator/signatures/<name>.md."""
    if not name or name.lower() in ('false', 'none', 'off'):
        return None
    sig_dir = Path(os.environ.get('MDGEN_SIGNATURES_DIR')
                   or Path(os.environ.get('XDG_CONFIG_HOME', HOME / '.config')) / 'markdown_generator/signatures')
    candidates = [
        Path(name).expanduser(),
        sig_dir / f'{name}.md',
        sig_dir / name,
        GEN / 'signatures' / f'{name}.md',
    ]
    for p in candidates:
        if p.is_file():
            return p.read_text(errors='replace').strip()
    warn(f'email: signature "{name}" not found (create {sig_dir / (name + ".md")})')
    return None


def _email_sig():
    parts = []
    for p in (GEN / 'email.mjs', GEN / 'targets/email.css'):
        st = p.stat()
        parts.append(f'{int(st.st_mtime)}:{st.st_size}')
    return '|'.join(parts)


def _ask_email_worker(payload, timeout=30.0):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(timeout)
        s.connect(str(EMAIL_SOCK))
        s.sendall((json.dumps(payload) + '\n').encode())
        chunks = []
        while True:
            b = s.recv(65536)
            if not b:
                break
            chunks.append(b)
            if b'\n' in b:
                break
    return json.loads(b''.join(chunks).decode().splitlines()[0])


def run_email_js(page, out, lint=False):
    """Run email.mjs via the warm Chrome worker (auto-started, 10 min idle exit); fallback one-shot."""
    payload = {'src': str(page), 'out': str(out), 'lint': bool(lint), 'sig': _email_sig()}
    for attempt in range(2):
        try:
            res = _ask_email_worker(payload)
            if res.get('stale'):
                time.sleep(0.05)
                raise OSError('stale worker')
            if not res.get('ok'):
                raise Fail('email.mjs failed: ' + res.get('error', 'unknown error'))
            return res
        except OSError:
            if attempt == 1:
                break
            subprocess.Popen(
                ['node', str(GEN / 'email.mjs'), str(NODE_DIR), '--serve', str(EMAIL_SOCK)],
                start_new_session=True, stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
            deadline = time.monotonic() + 6.0
            while time.monotonic() < deadline:
                if EMAIL_SOCK.exists():
                    try:
                        res = _ask_email_worker(payload)
                        if res.get('ok'):
                            return res
                        raise Fail('email.mjs failed: ' + res.get('error', 'unknown error'))
                    except OSError:
                        pass
                time.sleep(0.03)
    # fallback: one-shot node invocation
    cmd = ['node', str(GEN / 'email.mjs'), str(NODE_DIR), str(page), str(out)]
    if lint:
        cmd.append('--lint')
    r = subprocess.run(cmd, capture_output=True, text=True)
    warns = [line for line in r.stderr.splitlines() if line.strip()]
    if r.returncode:
        for w in warns:
            warn(w)
        raise Fail('email.mjs failed')
    info = json.loads(r.stdout)
    info['warnings'] = warns
    return info


def email(src, out, clipboard=True, open_app=False, lint=False):
    need('pandoc', 'node')
    if not CHROME.exists():
        raise Fail('Google Chrome.app is needed for email (brew install --cask google-chrome)', 1)
    if not node_setup():
        raise Fail('node helpers missing (see above)', 1)
    meta = email_front_matter(src)
    sig_md = resolve_signature(meta.get('signature'))
    with tempfile.TemporaryDirectory() as d:   # a private .html: never clobbers mdo's OUT.html
        md_in = src
        if sig_md:
            md_in = Path(d) / src.name
            md_in.write_text(src.read_text(errors='replace').rstrip() + '\n\n---\n\n::: signature\n' + sig_md + '\n:::\n')
        page = Path(d) / 'page.html'
        pandoc(md_in, page, 'email', resource_dir=src.parent)
        info = run_email_js(page, out, lint=lint)
        for line in info.get('warnings', ()):
            if line.strip():
                warn(line)
        doc = with_ext(out, '.email.html').read_text()
        subject = meta['subject'] or ('' if info['subject'] in (src.stem, 'page') else info['subject'])
        eml_path = with_ext(out, '.eml')
        eml_bytes = eml(doc, info['text'], subject, headers=meta, attachments=meta['attach'])
        eml_path.write_bytes(eml_bytes)
        if lint and len(eml_bytes) > 2_000_000:
            warn(f'email: .eml is {len(eml_bytes) / 1_000_000:.1f} MB (> 2 MB); check large images or attachments')
        if clipboard:
            plain_path = Path(d) / 'plain.txt'
            plain_path.write_text(info['text'])
            r = subprocess.run(
                ['osascript', '-l', 'JavaScript', str(GEN / 'clip.js'),
                 str(with_ext(out, '.email.html')), str(plain_path)],
                capture_output=True, text=True,
            )
            if r.returncode:
                raise Fail('clipboard copy failed: ' + r.stderr.strip())
    if open_app and OUTLOOK.exists():
        r = subprocess.run(['open', '-a', 'Microsoft Outlook', str(eml_path)], capture_output=True, text=True)
        if r.returncode:
            warn('could not open Outlook: ' + (r.stderr.strip() or f'exit {r.returncode}'))


def eml(doc, text, subject, headers=None, attachments=None):
    """alternative(text/plain, related(html, PNG/JPEG images as deduplicated cid: parts)).
    X-Unsent: 1 opens it as a draft in classic/legacy Outlook for Mac."""
    msg = EmailMessage()
    msg['X-Unsent'] = '1'
    if headers:
        for hdr, key in (('To', 'to'), ('Cc', 'cc'), ('Bcc', 'bcc')):
            if headers.get(key):
                msg[hdr] = ', '.join(headers[key])
    msg['Subject'] = subject
    msg.set_content(text)
    preheader = (headers or {}).get('preheader', '').strip()
    if preheader:
        # Hidden inbox preview snippet (only in .eml — never in clipboard HTML where RoosterJS could unhide it)
        pad = '&#847;&zwnj;&nbsp;' * 24
        ph = (f'<div style="display:none;font-size:1px;color:#ffffff;line-height:1px;'
              f'max-height:0px;max-width:0px;overflow:hidden;mso-hide:all">{html.escape(preheader)}{pad}</div>')
        doc = re.sub(r'(<body\b[^>]*>)', r'\1' + ph, doc, count=1)
    images = []
    seen = {}

    def cid(m):
        subtype, b64 = m.group(1).lower(), m.group(2)
        key = (subtype, b64)
        if key not in seen:
            images.append((subtype, base64.b64decode(b64)))
            seen[key] = f'cid:img{len(images)}@mdo'
        return seen[key]
    msg.add_alternative(re.sub(r'data:image/(png|jpeg);base64,([A-Za-z0-9+/=]+)', cid, doc), subtype='html')
    part = next(p for p in msg.iter_parts() if p.get_content_type() == 'text/html')
    for i, (subtype, data) in enumerate(images, 1):
        ext = 'jpg' if subtype == 'jpeg' else subtype
        part.add_related(data, 'image', subtype, cid=f'<img{i}@mdo>', disposition='inline', filename=f'img{i}.{ext}')
    for path in (attachments or ()):
        ctype, _ = mimetypes.guess_type(str(path))
        maintype, subtype = ctype.split('/', 1) if ctype and '/' in ctype else ('application', 'octet-stream')
        msg.add_attachment(path.read_bytes(), maintype=maintype, subtype=subtype, filename=path.name)
    return msg.as_bytes(policy=policy.SMTP)


def eml_problems(data):
    """What a mail client would trip over in an .eml (used by `test`)."""
    msg = message_from_bytes(data, policy=policy.default)
    problems = []
    body, plain = msg.get_body(('html',)), msg.get_body(('plain',))
    if not body or not plain:
        return ['missing text/html or text/plain part']
    page = body.get_content()
    cids = {p['Content-ID'].strip('<>') for p in msg.walk() if p['Content-ID']}
    refs = set(re.findall(r'src="cid:([^"]+)"', page))
    if refs != cids:
        problems.append(f'cid refs {sorted(refs)} != image parts {sorted(cids)}')
    for p in msg.walk():
        if p.get_content_maintype() == 'image' and p['Content-ID']:
            sub, raw = p.get_content_subtype(), p.get_content()
            if sub == 'png' and not raw.startswith(b'\x89PNG'):
                problems.append(f'{p["Content-ID"]} is not a PNG')
            elif sub == 'jpeg' and not raw.startswith(b'\xff\xd8\xff'):
                problems.append(f'{p["Content-ID"]} is not a JPEG')
            elif sub not in ('png', 'jpeg'):
                problems.append(f'{p["Content-ID"]} has unsupported image/{sub}')
    for pat, why in [(r'<svg', 'SVG'), (r'<style', '<style>'), (r'<[^>]*\sclass=', 'class='), (r'<script', 'script'),
                     (r'data:image', 'data: image'), (r'rgba?\(', 'rgb() color'), (r'var\(--', 'CSS variable')]:
        if re.search(pat, page):
            problems.append(f'{why} left in the HTML')
    if len(re.sub(r'<[^>]+>', '', page).strip()) < 20:
        problems.append('HTML body is empty')
    return problems


def preview(src, out_dir=None, slice_h=1100, open_app=False, silent=False):
    """Render Outlook Web (real RoosterJS paste), Classic Outlook (Word engine), Raw .eml,
    and Outlook Dark Mode side-by-side PNGs + DOM/CSS audit. Does not touch the clipboard."""
    need('pandoc', 'node')
    if not CHROME.exists():
        raise Fail('Google Chrome.app is needed for preview (brew install --cask google-chrome)', 1)
    if not node_setup():
        raise Fail('node helpers missing (see above)', 1)
    out_dir = Path(out_dir).expanduser().resolve() if out_dir else (Path(tempfile.gettempdir()) / f'mdgen-preview-{src.stem}')
    out_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as d:
        work = Path(d)
        stem = work / src.stem
        email(src, stem, clipboard=False, open_app=False, lint=False)
        email_html = with_ext(stem, '.email.html')
        eml_path = with_ext(stem, '.eml')
        raw_eml = eml_path.read_bytes()
        problems = eml_problems(raw_eml)
        msg = message_from_bytes(raw_eml, policy=policy.default)
        html_part = msg.get_body(('html',))
        plain_part = msg.get_body(('plain',))
        cid_map = {}
        for p in msg.walk():
            if p['Content-ID'] and p.get_content_maintype() == 'image':
                cid_id = p['Content-ID'].strip('<>')
                cid_map[cid_id] = f'data:{p.get_content_type()};base64,{base64.b64encode(p.get_content()).decode()}'
        eml_html = re.sub(r'cid:([^"\'\s>]+)', lambda m: cid_map.get(m.group(1), m.group(0)), html_part.get_content())
        eml_resolved_path = work / 'eml-resolved.html'
        eml_resolved_path.write_text(eml_html)
        plain_path = work / 'plain.txt'
        plain_path.write_text(plain_part.get_content() if plain_part else '')
        r = subprocess.run(
            ['node', str(GEN / 'preview.mjs'), str(NODE_DIR), str(email_html),
             str(eml_resolved_path), str(plain_path), str(out_dir), '--slice', str(slice_h)],
            capture_output=True, text=True,
        )
        if r.returncode:
            raise Fail('preview.mjs failed:\n' + (r.stderr or r.stdout).strip())
        audit = json.loads(r.stdout.strip().splitlines()[-1])
        audit['eml'] = {'bytes': len(raw_eml), 'cidImages': len(cid_map), 'problems': problems}
        (out_dir / 'audit.json').write_text(json.dumps(audit, indent=2) + '\n')
    rooster = audit['rooster']
    metrics = audit.get('metrics') or {}
    if not silent:
        print(f'Preview written to: {out_dir}')
        print(f'  .eml: {audit["eml"]["bytes"]:,} bytes, {audit["eml"]["cidImages"]} CID images, '
              f'HTML(cid)={metrics.get("htmlCidBytes", 0) / 1024:.1f} KB'
              + (' [>102 KB Gmail clip!]' if metrics.get('gmailClipRisk') else '')
              + f', problems={len(problems)}' + (f' ({"; ".join(problems)})' if problems else ''))
        print(f'  RoosterJS paste: source={rooster.get("pasteSource")} imgs={rooster["imgCount"]}/{audit["input"]["imgCount"]} '
              f'(broken={rooster["brokenImgs"]}, zeroW={rooster["zeroSizeImgs"]}) '
              f'pre={rooster["preCount"]}/{audit["input"]["preCount"]} '
              f'newlines_ok={rooster["preNewlinesPreserved"]} '
              f'max_pre_col={metrics.get("maxPreLineLen", 0)} '
              f'plain_urls={metrics.get("plainTextUrls", 0)}')
        for client, errs in (audit.get('caniemail') or {}).items():
            if isinstance(errs, list) and errs:
                print(f'  caniemail[{client}]: {len(errs)} issues ({errs[0]})')
        print('  Compare slices (Outlook Web vs Word): ' + ', '.join(str(out_dir / f) for f in audit['slices']['compare']))
        print('  Dark/Raw slices (Raw .eml vs Dark):   ' + ', '.join(str(out_dir / f) for f in audit['slices']['dark']))
    if open_app and audit['slices']['compare']:
        subprocess.run(['open', str(out_dir / audit['slices']['compare'][0])])
    return audit


# ── confluence: storage format (XHTML + ac:/ri: macros) for the Confluence skill ──
NS = 'xmlns:ac="http://atlassian.com/content" xmlns:ri="http://atlassian.com/resource/identifier"'
# what Confluence storage format keeps; anything else is reported (it gets dropped or escaped)
STORAGE_TAGS = set('p br hr h1 h2 h3 h4 h5 h6 a strong em b i u s del sub sup code pre blockquote ul ol li '
                   'table thead tbody tfoot tr th td colgroup col span div time'.split())


def confluence(src, out):
    need('pandoc')
    maybe_node(src)
    with tempfile.TemporaryDirectory() as d:
        frag = Path(d) / 'body.html'
        pandoc(src, frag, 'confluence')
        body = frag.read_text()
    attach = with_ext(out, '.confluence')
    shutil.rmtree(attach, ignore_errors=True)
    body, title, files = storage(body, src, attach)
    try:
        ET.fromstring(f'<root {NS}>{body}</root>')
    except ET.ParseError as e:
        raise Fail(f'confluence: storage format is not well-formed XML ({e})')
    with_ext(out, '.confluence.html').write_text(body)
    with_ext(out, '.confluence.json').write_text(json.dumps(
        {'title': title or src.stem, 'body': with_ext(out, '.confluence.html').name,
         'attachments_dir': attach.name if files else None, 'attachments': files}, indent=2) + '\n')


def storage(body, src, attach):
    """pandoc + confluence.lua output → storage format: page title out of the body, every
    image / inline SVG → an attachment + <ac:image>, tags Confluence lacks unwrapped."""
    files = []

    def add(name, data):
        attach.mkdir(parents=True, exist_ok=True)
        (attach / name).write_bytes(data)
        files.append(name)
        return name

    title = None
    m = re.match(r'\s*<h1[^>]*>(.*?)</h1>\s*', body, re.S)
    if m:   # the first H1 is the page title (front matter title: became one in document.lua)
        title = html.unescape(re.sub(r'<[^>]+>', '', m.group(1))).strip()
        body = body[m.end():]
    body = re.sub(r'</?(figure|section|nav|aside|header|footer|main|article)\b[^>]*>', '', body)
    body = re.sub(r'<figcaption[^>]*>(.*?)</figcaption>', r'<p><em>\1</em></p>', body, flags=re.S)

    def image(name, alt='', width=None):
        w = f' ac:width="{width}"' if width else ''
        a = f' ac:alt="{html.escape(alt)}"' if alt else ''
        return f'<ac:image{a}{w}><ri:attachment ri:filename="{name}" /></ac:image>'

    def svg_out(s):   # inline <svg> (mermaid, dot, math) → diagram-N.svg
        if 'xmlns=' not in s[:300]:
            s = s.replace('<svg', '<svg xmlns="http://www.w3.org/2000/svg"', 1)
        w = re.search(r'<svg[^>]*?\swidth="([\d.]+)(?:px)?"', s)
        return image(add(f'diagram-{len(files) + 1}.svg', s.encode()), 'diagram', w and round(float(w.group(1))))
    body = replace_svgs(body, svg_out)

    def img(m):
        tag = m.group(0)
        srcm, altm = re.search(r'\ssrc="([^"]*)"', tag), re.search(r'\salt="([^"]*)"', tag)
        widthm = re.search(r'width:\s*([\d.]+)px', tag) or re.search(r'\swidth="(\d+)"', tag)
        url, alt = html.unescape(srcm.group(1)) if srcm else '', html.unescape(altm.group(1)) if altm else ''
        width = widthm and round(float(widthm.group(1)))
        d = re.match(r'data:image/(png|svg\+xml|jpeg|gif);base64,(.*)', url, re.S)
        if d:
            ext = {'svg+xml': 'svg', 'jpeg': 'jpg'}.get(d.group(1), d.group(1))
            return image(add(f'diagram-{len(files) + 1}.{ext}', base64.b64decode(d.group(2))), alt, width)
        if re.match(r'https?://', url):
            return f'<ac:image><ri:url ri:value="{html.escape(url)}" /></ac:image>'
        path = next((p for p in (Path(url), src.parent / url, Path(ASSETS) / url) if p.is_file()), None)
        if not path:
            warn(f'confluence: image not found: {url}')
            return f'<p>[missing image: {html.escape(url)}]</p>'
        return image(add(path.name if path.name not in files else f'{len(files) + 1}-{path.name}', path.read_bytes()),
                     alt, width)
    body = re.sub(r'<img\b[^>]*>', img, body)
    body = re.sub(r'\s(role|aria-[\w-]+|data-[\w-]+|tabindex)="[^"]*"', '', body)
    # named entities → numeric: storage format is XML, which knows only the five basic ones
    body = re.sub(r'&([a-zA-Z][a-zA-Z0-9]*);', lambda m: m.group(0) if m.group(1) in ('amp', 'lt', 'gt', 'quot', 'apos')
                  else f'&#{name2codepoint[m.group(1)]};' if m.group(1) in name2codepoint else m.group(0), body)
    text = re.sub(r'<!\[CDATA\[.*?\]\]>', '', body, flags=re.S)   # code is not markup
    for tag in sorted({t.lower() for t in re.findall(r'<([a-zA-Z][\w:-]*)', text)
                       if not t.startswith(('ac:', 'ri:'))} - STORAGE_TAGS):
        warn(f'confluence: <{tag}> is not storage format; Confluence will drop or escape it')
    return body.strip() + '\n', title, files


def replace_svgs(s, fn):
    """Replace each top-level <svg>…</svg> (nested ones counted) with fn(svg)."""
    out, i = [], 0
    while (start := s.find('<svg', i)) != -1:
        depth, j = 0, start
        for m in re.finditer(r'<(/?)svg\b[^>]*?(/?)>', s[start:]):
            if m.group(2):
                continue
            depth += -1 if m.group(1) else 1
            if depth == 0:
                j = start + m.end()
                break
        else:
            break
        out += [s[i:start], fn(s[start:j])]
        i = j
    return ''.join(out) + s[i:]


# ── test: regression check against a recorded baseline ──────────────────────
FIXTURES = {'examples': DOT / 'doc/Markdown_Examples.md', 'plain': GEN / 'tests/plain.md',
            'confluence': GEN / 'tests/confluence.md',
            'email_theme': GEN / 'tests/email_theme.md', 'email_dark': GEN / 'tests/email_dark.md'}
BASELINE = Path(os.environ.get('XDG_CACHE_HOME', HOME / '.cache')) / 'markdown_generator/baseline'


def quiet(fn, *a, **kw):
    """Run fn, return (exception or None, warnings it printed)."""
    buf = io.StringIO()
    with contextlib.redirect_stderr(buf):
        try:
            fn(*a, **kw)
            err = None
        except Fail as e:
            err = e
    return err, [line for line in buf.getvalue().splitlines() if line.strip()]


def test(update=False):
    need('pdftoppm', 'magick')
    results = []

    def check(name, ok, detail=''):
        results.append(ok)
        print(f'  {"✔" if ok else "✘"} {name}' + (f'  ({detail})' if detail and not ok else ''))

    with tempfile.TemporaryDirectory() as work:
        work = Path(work)
        print('build (PDF pages vs baseline, 1% colour fuzz)')
        for name, src in FIXTURES.items():
            if name == 'confluence':   # has a remote image: a screen build would fetch it
                continue
            err, warns = quiet(build, src, work / name, open_='none')
            check(f'{name}: builds without warnings', not err and not warns, str(err) if err else '; '.join(warns))
            if err:
                continue
            (work / f'{name}-pages').mkdir()
            pages = pdf_pages(work / f'{name}.pdf', work / f'{name}-pages', 100)
            base = BASELINE / name
            if update:
                shutil.rmtree(base, ignore_errors=True)
                base.mkdir(parents=True)
                for p in pages:
                    shutil.copy(p, base / p.name)
                check(f'{name}: baseline recorded ({len(pages)} pages)', True)
                continue
            old = sorted(base.glob('p-*.png'))
            if not old:
                check(f'{name}: baseline exists', False, 'run: mdgen.py test --update')
                continue
            check(f'{name}: {len(pages)} pages', len(pages) == len(old), f'baseline has {len(old)}')
            diff = [p.name for p, o in zip(pages, old) if subprocess.run(
                ['magick', 'compare', '-metric', 'AE', '-fuzz', '1%', str(o), str(p), 'null:'],
                capture_output=True, text=True).stderr.split()[:1] != ['0']]
            check(f'{name}: pages match the baseline', not diff, 'differ: ' + ', '.join(diff))

        print('email (.eml structure, caniemail lint, themes, front matter)')
        for name in ('email_theme', 'email_dark'):
            out = work / f'mail_{name}'
            err, warns = quiet(email, FIXTURES[name], out, clipboard=False, lint=True)
            check(f'{name}: builds, lint clean', not err and not warns, str(err) if err else '; '.join(warns))
            if err:
                continue
            problems = eml_problems(with_ext(out, '.eml').read_bytes())
            check(f'{name}: .eml structure', not problems, '; '.join(problems))
            page = with_ext(out, '.email.html').read_text()
            if name == 'email_theme':
                check('email_theme: theme kept (executive accent #0b3d91)', '#0b3d91' in page)
                # what real Outlook 2013 renders (unspam.email, 2026-12-03) taught us about Word
                pre = re.search(r'<pre[^>]*>(.*?)</pre>', page, re.S)
                for what, ok in [
                    ('headings carry colour/size on a <span> (Word drops them on <h1-6>)',
                     all(re.match(r'\s*<span style="color:', m) for m in re.findall(r'<h[1-6][^>]*>(.{0,40})', page, re.S))),
                    ('table headers carry white text on a <span>', bool(re.search(r'<th[^>]*>\s*<span style="color:#ffffff', page))),
                    ('code keeps its lines (no text-style <span> wrapped round <pre> content)',
                     bool(pre) and pre.group(1).count('\n') >= 4 and not re.search(r'<span style="[^"]*font-family', pre.group(1))),
                    ('task list has no <li> bullets (Word ignores list-style:none)',
                     not re.search(r'<li[^>]*>(?:(?!</li>).){0,400}?[☐☑]', page, re.S)),
                    ('coloured blocks spaced by spacer rows (Word ignores table margins)', 'font-size:1px' in page),
                    # Outlook on the web paste (2026-12-03): strips colour/size/font unless the HTML is from Word
                    ('marked as Word HTML (Outlook web keeps pasted colours)', 'content="Word.Document"' in page),
                    ('every <img> has width= (Outlook drops max-width)',
                     all(re.search(r'\swidth="\d+"', t) for t in re.findall(r'<img\b[^>]*>', page))),
                    ('metric tiles are table cells (Outlook drops <li> borders)',
                     '>38%<' in page and not re.search(r'<li[^>]*border-top', page)),
                    ('tile gap is a % cell (50%+50% squeezed a px gap to 1px)', '<td width="2.0%"' in page),
                    ('full-width body (no 720px column cap)', 'max-width:720px' not in page),
                    ('language, alert & callout icons rendered as 2x PNGs',
                     len(re.findall(r'<img\b[^>]*>', page)) >= 4),
                    ('code card has header bar with language label',
                     bool(re.search(r'border-left:3px solid #[0-9a-f]{6}.*?>sql<', page, re.S)))]:
                    check(f'email_theme: {what}', ok)
                # Real RoosterJS paste round-trip check (Outlook Web / New Outlook)
                err_p, _ = quiet(preview, FIXTURES['email_theme'], work / 'preview_theme', silent=True)
                check('email_theme: RoosterJS preview runs cleanly', not err_p, str(err_p) if err_p else '')
                if not err_p:
                    aud = json.loads((work / 'preview_theme/audit.json').read_text())
                    r = aud['rooster']
                    check('email_theme: RoosterJS detects WordDesktop paste', r.get('pasteSource') == 'WordDesktop', str(r.get('pasteSource')))
                    check('email_theme: RoosterJS keeps all images (0 lost, 0 broken)',
                          r.get('imagesLost') == 0 and r.get('brokenImgs') == 0, str(r))
                    check('email_theme: RoosterJS keeps <pre> line breaks', bool(r.get('preNewlinesPreserved')))
            else:
                check('email_dark: dark theme falls back to light (no #1a1b26)', '#1a1b26' not in page.lower())

        att = work / 'plan.csv'
        att.write_text('a,b\n1,2\n')
        hdr_md = work / 'headers.md'
        hdr_md.write_text(
            '---\n'
            'to: priya@example.com, ops@example.com\n'
            'cc:\n  - lead@example.com\n'
            'subject: "Q4 backfill: ready"\n'
            'attach:\n  - plan.csv\n'
            '---\n\n'
            'Hi team, quick update on the rollout with enough body text for validation.\n'
        )
        hdr_out = work / 'mail_headers'
        err, warns = quiet(email, hdr_md, hdr_out, clipboard=False)
        check('email_headers: builds cleanly', not err and not warns, str(err) if err else '; '.join(warns))
        if not err:
            raw = with_ext(hdr_out, '.eml').read_bytes()
            check('email_headers: .eml structure', not eml_problems(raw), '; '.join(eml_problems(raw)))
            m = message_from_bytes(raw, policy=policy.default)
            atts = [p.get_filename() for p in m.iter_attachments()]
            for what, ok in [
                ('To header populated', 'priya@example.com' in (m['To'] or '') and 'ops@example.com' in (m['To'] or '')),
                ('Cc header populated', 'lead@example.com' in (m['Cc'] or '')),
                ('Subject header from front matter', m['Subject'] == 'Q4 backfill: ready'),
                ('attach: included as attachment', atts == ['plan.csv']),
                ('subject: does not inject <h1> into body', '<h1' not in with_ext(hdr_out, '.email.html').read_text()),
            ]:
                check(f'email_headers: {what}', ok)

        # New Tier 1-3 email enrichments: buttons, progress, chart, columns, preheader, signature, structured plain text
        sig_dir = work / 'sigs'
        sig_dir.mkdir()
        (sig_dir / 'work.md').write_text('**Dan Baker** · Platform Engineering\n\n[Status page](https://status.example.com)\n')
        rich_md = work / 'rich.md'
        rich_md.write_text(
            '---\n'
            'theme: executive\n'
            'subject: "Rollout check-in"\n'
            'preheader: "80% migrated, zero errors"\n'
            'signature: work\n'
            '---\n\n'
            'Status update with [Open Runbook](https://example.com/runbook){.button} '
            '[Rollback](https://example.com/rollback){.button .bad}\n\n'
            '[Approve release](https://example.com/approve){.button .ok} '
            '[View diff](https://example.com/diff){.button .secondary}\n\n'
            '::: progress\n'
            '- Database migration: 80%\n'
            '- API cutover: 3/5\n'
            ':::\n\n'
            '::: chart\n'
            '- Direct: 4,200\n'
            '- Organic: 3,100\n'
            ':::\n\n'
            '::: sparkline\n'
            '- Deploys: 12, 19, 15, 27, 38\n'
            ':::\n\n'
            '::: steps\n'
            '- [x] Design\n'
            '- [>] Canary\n'
            '- [ ] Rollout\n'
            ':::\n\n'
            ':::: columns\n'
            '::: column\n'
            'Left column details.\n'
            ':::\n'
            '::: column\n'
            'Right column details.\n'
            ':::\n'
            '::::\n'
        )
        rich_out = work / 'mail_rich'
        old_sig_env = os.environ.get('MDGEN_SIGNATURES_DIR')
        os.environ['MDGEN_SIGNATURES_DIR'] = str(sig_dir)
        try:
            err, warns = quiet(email, rich_md, rich_out, clipboard=False, lint=True)
        finally:
            if old_sig_env is None:
                os.environ.pop('MDGEN_SIGNATURES_DIR', None)
            else:
                os.environ['MDGEN_SIGNATURES_DIR'] = old_sig_env
        check('email_rich: builds, lint clean', not err and not warns, str(err) if err else '; '.join(warns))
        if not err:
            raw = with_ext(rich_out, '.eml').read_bytes()
            check('email_rich: .eml structure', not eml_problems(raw), '; '.join(eml_problems(raw)))
            m = message_from_bytes(raw, policy=policy.default)
            eml_html_txt = m.get_body(('html',)).get_content()
            plain_txt = m.get_body(('plain',)).get_content()
            clip_html_txt = with_ext(rich_out, '.email.html').read_text()
            for what, ok in [
                ('preheader present in .eml HTML', '80% migrated, zero errors' in eml_html_txt),
                ('preheader omitted from clipboard .email.html', '80% migrated, zero errors' not in clip_html_txt),
                ('signature preset appended', 'Platform Engineering' in clip_html_txt and 'Platform Engineering' in plain_txt),
                ('structured text/plain preserves link URLs', 'https://example.com/approve' in plain_txt and 'https://status.example.com' in plain_txt),
                ('structured text/plain includes ASCII progress/chart bars', '[########--]' in plain_txt and '[##########]' in plain_txt),
                ('buttons rendered as table cells', 'Approve release' in clip_html_txt and 'padding:8px 18px' in clip_html_txt),
                ('progress bar rendered as % table cells', 'width="80%"' in clip_html_txt and 'width="60%"' in clip_html_txt),
                ('chart rendered as 3-col table', 'width="52%"' in clip_html_txt and '4,200' in clip_html_txt),
                ('sparkline rendered as vertical bar table + delta', '+217%' in clip_html_txt and 'Deploys:' in plain_txt),
                ('steps rendered as pipeline cards', 'ACTIVE' in clip_html_txt and '[>] Canary' in plain_txt),
                ('columns rendered as side-by-side table', 'Left column details.' in clip_html_txt and 'width="48%"' in clip_html_txt),
            ]:
                check(f'email_rich: {what}', ok)

        print('confluence (storage format)')
        for name in ('confluence', 'examples'):
            out = work / f'conf_{name}'
            err, warns = quiet(confluence, FIXTURES[name], out)
            check(f'{name}: converts to well-formed storage XML', not err, str(err))
            if err:
                continue
            body = with_ext(out, '.confluence.html').read_text()
            names = re.findall(r'ri:filename="([^"]+)"', body)
            check(f'{name}: {len(names)} attachments referenced and written',
                  all((with_ext(out, '.confluence') / n).is_file() for n in names), str(names))
            for w in warns:
                print(f'    ! {w}')
            if name != 'confluence':
                continue
            meta = json.loads(with_ext(out, '.confluence.json').read_text())
            check('confluence: page title from front matter', meta['title'] == 'Orders backfill runbook', meta['title'])
            tasks_end = body.find('</ac:task-list>')
            for what, ok in [('code macro + language', '<ac:parameter ac:name="language">sql' in body),
                             ('"]]>" inside code survives', ']]]]><![CDATA[>' in body),
                             ('caution → warning panel', 'ac:name="warning"><ac:parameter ac:name="title">Caution' in body),
                             ('callout → titled panel', '>Index, not partitioning</ac:parameter>' in body),
                             ('task list', '<ac:task-status>complete' in body),
                             ('toc macro', 'ac:name="toc"' in body),
                             ('badge → status', 'ac:name="colour">Green' in body),
                             ('details → expand', 'ac:name="expand"' in body),
                             ('remote image → ri:url', 'ri:url ri:value="https://example.com/logo.png"' in body),
                             ('footnote list after the task list', 0 < tasks_end < body.find('<li id="fn1"'))]:
                check(f'confluence: {what}', ok)
            diagram = (with_ext(out, '.confluence') / 'diagram-1.svg').read_text()
            check('confluence: dark theme diagram drawn light', '#1a1b26' not in diagram.lower())
    failed = results.count(False)
    print(f'\n{len(results) - failed}/{len(results)} passed' + ('' if not failed else f', {failed} FAILED'))
    return 1 if failed else 0


# ── polish: Claude in the Rex session "email" (rules: email_agent/CLAUDE.md) ──
# Callers: nvim <leader>mdr / :EmailPolish, bansho's AI view (Polish). Watch it: Rex prefix+w → email.
AGENT = 'email'
AGENT_DIR = GEN / 'email_agent'
AGENT_LAST = Path(f'/tmp/mdgen-email-last-{os.getuid()}')
AGENT_TTL = 600   # auto-/clear when switching files or after 10 min idle
AGENT_CMD = ['claude', '--permission-mode', 'auto', '--tools', 'Read,Edit',
             '--strict-mcp-config', '--disable-slash-commands', '--no-chrome']
REX_APP_CLI = HOME / 'Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex'


def rex(*args, check=True):
    """stdout of one rex CLI call (JSON decoded when it parses); Fail when it exits non-zero and check is set."""
    exe = shutil.which('rex') or (str(REX_APP_CLI) if REX_APP_CLI.exists() else None)
    if not exe:
        raise Fail('rex not found: install Rex.app (~/.dotfiles/setup.sh check)', 1)
    r = subprocess.run([exe, *args], capture_output=True, text=True)
    if r.returncode and check:
        raise Fail(f'rex {args[0]}: {(r.stderr or r.stdout).strip()}', 1)
    try:
        return json.loads(r.stdout)
    except ValueError:
        return r.stdout


def agent_state(block):
    """Claude's program status in BLOCK (session, block): idle | working | done | blocked | error | '' (none)."""
    recs = rex('block', 'call', '-s', block[0], '-b', block[1], 'program_status', check=False)
    recs = recs.get('records') if isinstance(recs, dict) else None
    return (recs or [{}])[0].get('state', '')


def agent_wait(block, until, timeout):
    """Poll BLOCK until its state is in UNTIL; returns the last state (timeout: whatever it was)."""
    end = time.time() + timeout
    while True:
        st = agent_state(block)
        if st in until or time.time() > end:
            return st
        time.sleep(0.3)


def claude_trust(folder):
    """Pre-trust folder in ~/.claude.json so Claude doesn't block on the workspace trust dialog."""
    cfg = Path(os.environ['CLAUDE_CONFIG_DIR']) / '.claude.json' if os.environ.get('CLAUDE_CONFIG_DIR') else HOME / '.claude.json'
    try:
        exists = cfg.exists()
        mode = cfg.stat().st_mode & 0o777 if exists else 0o600
        data = json.loads(cfg.read_text()) if exists else {}
    except (OSError, ValueError):
        return
    if not isinstance(data, dict):
        return
    key = str(Path(folder).resolve())
    proj = data.setdefault('projects', {}).setdefault(key, {})
    if proj.get('hasTrustDialogAccepted') is True:
        return
    proj['hasTrustDialogAccepted'] = True
    tmp = cfg.with_name(f'.{cfg.name}.{os.getpid()}.tmp')
    try:
        tmp.write_text(json.dumps(data, indent=2) + '\n')
        os.chmod(tmp, mode)
        os.replace(tmp, cfg)
    except OSError:
        tmp.unlink(missing_ok=True)


def agent_ensure():
    """(session, block) running Claude in the Rex session "email" (started if missing), and whether it is fresh.
    rex looks blocks up only in the caller's session, so every call passes -s."""
    for sess in rex('ls', '--json')['sessions']:
        if sess['label'] != AGENT:
            continue
        view = rex('session', 'inspect', sess['session_id'], '--json')
        block = next((w['focused_block_id'] for w in view['windows'] if w['window_id'] == view['active_window_id']), None)
        proc = rex('block', 'call', '-s', sess['session_id'], '-b', block, 'process', check=False) if block else None
        if isinstance(proc, dict) and ((proc.get('foreground') or {}).get('argv0') or '').endswith('claude'):
            return (sess['session_id'], block), False
        rex('kill', sess['session_id'], check=False)   # claude exited: start over
    claude_trust(AGENT_DIR)
    made = rex('new', AGENT, '-c', str(AGENT_DIR), '--window', AGENT, '--json', '--', *AGENT_CMD)
    block = (made['session_id'], made['initial_windows'][0]['block_ids'][0])
    if agent_wait(block, ('idle', 'blocked'), 90) != 'idle':
        raise Fail('email agent did not start: Rex prefix+w → email, look at it, ctrl+c twice, retry', 1)
    time.sleep(1.5)  # the TUI drops input sent the instant it is ready
    return block, True


def agent_prompt(block, text):
    rex('send', '-s', block[0], '-b', block[1], text)
    rex('send-key', '-s', block[0], '-b', block[1], 'enter')


def last_reply(screen):
    """The agent's last answer, read off its pane: the last ⏺ block that is not a tool call."""
    lines = screen.split('\n')
    starts = [i for i, l in enumerate(lines) if l.startswith('⏺ ') and not re.match(r'⏺ [A-Z]\w+\(', l)]
    if not starts:
        return ''
    out = []
    for i in range(starts[-1], len(lines)):
        l = lines[i]
        if i > starts[-1] and (l.startswith(('✻', '─', '⏺'))):
            break
        out.append(re.sub(r'^(⏺ |  )', '', l))
    return '\n'.join(out).strip()


def polish(src, lines=None, note=None):
    req = f'polish {src}' + (f' lines {lines}' if lines else '')
    req += f' — {note.strip()}' if note and note.strip() else ''
    before = src.stat().st_mtime_ns
    block, fresh = agent_ensure()
    if not fresh:
        try:
            st = AGENT_LAST.stat()
            stale = (time.time() - st.st_mtime) > AGENT_TTL or AGENT_LAST.read_text().strip() != str(src)
        except OSError:
            stale = False
        if stale:
            agent_prompt(block, '/clear')
            time.sleep(0.8)
            agent_wait(block, ('idle',), 5)
    try:
        AGENT_LAST.write_text(str(src))
    except OSError:
        pass
    agent_prompt(block, req)
    agent_wait(block, ('working', 'blocked'), 10)   # wait for it to pick the prompt up
    st = agent_wait(block, ('idle', 'done', 'blocked', 'error'), 300)
    if st == 'blocked':
        raise Fail('email agent is asking something: Rex prefix+w → email', 3)
    if st not in ('idle', 'done'):
        raise Fail(f'email agent: {st or "no status"} after 5 min. Look at it: Rex prefix+w → email', 3)
    screen = rex('capture', '-s', block[0], '-b', block[1], '--trim', '--unwrap', check=False)
    reply = last_reply('\n'.join(screen.split('\n')[-200:])) if isinstance(screen, str) else ''
    if reply:
        print(reply)
    if src.stat().st_mtime_ns == before:
        raise Fail('email agent left the file unchanged: Rex prefix+w → email', 4)


# ── cli ──────────────────────────────────────────────────────────────────────
def main(argv=None):
    ap = argparse.ArgumentParser(prog='mdgen.py', description=__doc__.split('\n\n')[0])
    sub = ap.add_subparsers(dest='cmd', required=True)
    for name in ('build', 'email', 'confluence'):
        p = sub.add_parser(name)
        p.add_argument('src', type=Path)
        p.add_argument('out', nargs='?')
        if name == 'build':
            p.add_argument('--open', choices=('html', 'pdf', 'none'), default='html')
            p.add_argument('--html-only', action='store_true', help='skip PDF + PNG (rebuild on save)')
        if name == 'email':
            p.add_argument('--open', action='store_true', help='open the .eml draft directly in Legacy Outlook')
            p.add_argument('--no-clipboard', action='store_true')
            p.add_argument('--lint', action='store_true', help='run caniemail (doiuse-email) CSS lint')
    p = sub.add_parser('preview', help='render Outlook Web (RoosterJS), Classic Word, Raw .eml & Dark Mode PNGs + audit')
    p.add_argument('src', type=Path)
    p.add_argument('out_dir', nargs='?', help='directory for PNG slices & audit.json (default: /tmp/mdgen-preview-<stem>)')
    p.add_argument('--slice', type=int, default=1100, help='slice height in px (default: 1100)')
    p.add_argument('--open', action='store_true', help='open the first comparison PNG')
    p = sub.add_parser('polish', help='Claude in the Rex session "email" rewrites the file in place, prints its reply')
    p.add_argument('src', type=Path)
    p.add_argument('--lines', help='A-B: only these lines (partial selection)')
    p.add_argument('--note', help='extra instruction, e.g. "shorter"')
    sub.add_parser('test').add_argument('--update', action='store_true', help='record the current output as the baseline')
    sub.add_parser('node', help='install the node helpers now, npm output on screen (./setup.sh)')
    sub.add_parser('node-check', help='exit 0 if the node helpers are installed')
    p = sub.add_parser('_png')
    p.add_argument('pdf')
    p.add_argument('png')
    a = ap.parse_args(argv)
    try:
        if a.cmd == 'test':
            return test(a.update)
        if a.cmd == 'node':
            return 0 if node_setup(show=True) else 3
        if a.cmd == 'node-check':
            return 0 if node_ok() else 1
        if a.cmd == '_png':
            png(a.pdf, a.png)
            return 0
        src = a.src.expanduser().resolve()
        if not src.is_file():
            raise Fail(f'no such file: {src}', 1)
        if a.cmd == 'polish':
            polish(src, a.lines, a.note)
            return 0
        if a.cmd == 'preview':
            preview(src, a.out_dir, slice_h=a.slice, open_app=a.open)
            return 0
        out = Path(a.out).expanduser().resolve() if a.out else src.with_suffix('')
        if a.cmd == 'build':
            build(src, out, a.open, a.html_only)
        elif a.cmd == 'email':
            email(src, out, clipboard=not a.no_clipboard, open_app=a.open, lint=a.lint)
        else:
            confluence(src, out)
        return 0
    except Fail as e:
        warn(str(e))
        return e.code


if __name__ == '__main__':
    sys.exit(main())
