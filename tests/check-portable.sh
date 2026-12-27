#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -B scripts/check_release.py
python3 -B tests/ledger-order.py
python3 -B tests/git-preview.py
python3 -B tests/build-stop.py
python3 -B tests/build-stage.py
python3 -B tests/swift-entry.py
bash -n build.sh
for file in *.mjs scripts/*.mjs tests/*.mjs; do node --check "$file"; done
python3 -B - <<'PY'
import shlex
from pathlib import Path
copies = [shlex.split(line) for line in Path('build.sh').read_text().splitlines() if line.startswith('cp ')]
for file in [*Path('.').glob('*.mjs'), Path('scripts/telemetry.mjs')]:
    destination = '$res/' if file.parent == Path('.') else '$res/scripts/'
    if not any(str(file) in row[1:-1] and row[-1] == destination for row in copies):
        raise SystemExit(f'Runtime module missing from build.sh: {file}')
PY
for test in tests/test-*.mjs; do
    echo "$test"
    node "$test"
done
echo "Portable checks complete"
