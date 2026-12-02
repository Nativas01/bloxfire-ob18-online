#!/usr/bin/env python3
"""Create a safe, independent dev HTML from the exact published-main source.
The input is read-only; output is created elsewhere. No network or database access.
"""
from __future__ import annotations
import argparse
import hashlib
import re
import shutil
from pathlib import Path
from build_original_patch import transform as transform_persistence_v2

EXPECTED_SHA256 = '3edba62c577cb27925924655e6c20f581469638367c03a3323869f68b62cf477'
ROOT = Path(__file__).resolve().parents[1]


def build(source: Path, outdir: Path) -> Path:
    raw = source.read_bytes()
    actual = hashlib.sha256(raw).hexdigest()
    if actual != EXPECTED_SHA256:
        raise SystemExit(f'Unexpected source hash {actual}; expected {EXPECTED_SHA256}. No output written.')
    text = raw.decode('utf-8')
    text, n = re.subn(r"var U='https://[a-z0-9]+\.supabase\.co',K='[^']+'",
                      "var U=window.__BLOXFIRE_LOCAL_SUPABASE_URL||'http://127.0.0.1:54321',K=window.__BLOXFIRE_LOCAL_ANON_KEY||'LOCAL_ANON_KEY_NOT_CONFIGURED'",
                      text, count=1)
    if n != 1:
        raise SystemExit('Could not identify the expected Supabase client config; no output written.')
    if text.count('window.__BLOX_SUPABASE__=c;') != 1:
        raise SystemExit('Expected one Supabase client export; no output written.')
    text = text.replace('window.__BLOX_SUPABASE__=c;',
                        'window.__BLOX_SUPABASE_LOCAL__=c;window.__BLOX_SUPABASE__=c;', 1)
    # Apply the reviewed V2 handlers and fail-closed profile/state gate to the dev-only copy.
    # transform() is source-guarded by its exact replacement contract; it never writes source HTML.
    text = transform_persistence_v2(text)
    head = re.search(r'<head(?:\s[^>]*)?>', text, re.I)
    if not head:
        raise SystemExit('Missing <head>; no output written.')
    text = text[:head.end()] + '\n<script src="./local-config.js"></script>\n<script src="./dev-network-guard.js"></script>\n' + text[head.end():]
    body_matches = list(re.finditer(r'</body\s*>', text, re.I))
    if not body_matches:
        raise SystemExit('Missing </body>; no output written.')
    match = body_matches[-1]
    text = text[:match.start()] + '<script src="./persistence-v2.js"></script>\n<script src="./local-test-auth.js"></script>\n' + text[match.start():]

    outdir.mkdir(parents=True, exist_ok=True)
    out = outdir / 'index.html'
    if out.exists():
        raise SystemExit(f'{out} already exists; choose an empty output directory.')
    (outdir / 'dev-network-guard.js').write_bytes((ROOT / 'dev/dev-network-guard.js').read_bytes())
    (outdir / 'local-config.js').write_bytes((ROOT / 'dev/local-config.js').read_bytes())
    (outdir / 'persistence-v2.js').write_bytes((ROOT / 'dev/persistence-v2.js').read_bytes())
    (outdir / 'local-test-auth.js').write_bytes((ROOT / 'dev/local-test-auth.js').read_bytes())
    out.write_text(text, encoding='utf-8')
    return out


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='read-only published-main index.html')
    parser.add_argument('--out', required=True, type=Path, help='new/empty output directory')
    args = parser.parse_args()
    print(build(args.source, args.out))
