#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT
#
# Consumes ontology/affidavit-binding.ttl + ontology/affidavit-contract.ttl with the pinned
# qri-consumer-binding-pack (from consumer-pack.pin) and writes the generated files. Nothing generated is
# ever hand-edited. The pack is read from an export, never written to.
# Usage: scripts/consume.sh [--out DIR] [--pack-root DIR]
#   --out DIR        write the projected tree (default: install into lib/ and priv/ of this repo)
#   --pack-root DIR  directory holding packs/ (default: git archive of pack_commit from $MARKETPLACE_REPO,
#                    or $PACK_ROOT when set; the scratch export is acceptable while pack_commit is PENDING)
#   ASH_AFFIDAVIT_PIN overrides the pin file path (used by the stale-pin court).
#   ASH_AFFIDAVIT_REGISTRY_FILE / AFFIDAVIT_REPO, ASH_AFFIDAVIT_EXT_PACK_ROOT / MARKETPLACE_REPO: sources for the
#   artifact pin registry and extension pack checks (exit 65 when neither resolves).
# Exit: 0 ok, 64 usage, 65 no pack source, 66 pack export does not match pack_fingerprint
# (REFUSED:PACK_FINGERPRINT_STALE for either pack, REFUSED:PACK_CONTENT_DIGEST_STALE, REFUSED:ARTIFACT_PIN_REGISTRY_STALE, REFUSED:EXT_PACK_DIGEST_MISMATCH, or REFUSED:CONTRACT_DIGEST_STALE; nothing is written).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT=""; PACK_ROOT="${PACK_ROOT:-}"
while [ $# -gt 0 ]; do
  case "$1" in --out) OUT="$2"; shift 2;; --pack-root) PACK_ROOT="$2"; shift 2;; *) echo "unknown arg $1" >&2; exit 64;; esac
done

PIN_FILE="${ASH_AFFIDAVIT_PIN:-$ROOT/consumer-pack.pin}"
pin() { sed -n "s/^$1 *= *\"\(.*\)\"/\1/p" "$PIN_FILE" | head -1; }
SCRATCH="$(mktemp -d)"; trap 'rm -rf "$SCRATCH"' EXIT

if [ -z "$PACK_ROOT" ]; then
  COMMIT="$(pin pack_commit)"
  REPO="${MARKETPLACE_REPO:-}"
  if [ "$COMMIT" = "PENDING_COORDINATOR" ] || [ -z "$REPO" ]; then
    echo "consume.sh: no pack source (pack_commit=$COMMIT); set PACK_ROOT or MARKETPLACE_REPO" >&2; exit 65
  fi
  mkdir -p "$SCRATCH/mkt"; git -C "$REPO" archive "$COMMIT" packs/qri-consumer-binding-pack packs/qri-qualification-profile-pack | tar -x -C "$SCRATCH/mkt"
  PACK_ROOT="$SCRATCH/mkt"
fi
PACK="$PACK_ROOT/packs/qri-consumer-binding-pack"

# Fail closed on a stale pin: the pack export must hash to pack_fingerprint before anything is projected.
# Nothing is written on refusal (exit 66).
WANT_FP="$(pin pack_fingerprint)"
HAVE_FP="$(python3.11 "$ROOT/scripts/pack_fingerprint.py" "$PACK")"
if [ "$HAVE_FP" != "$WANT_FP" ]; then
  echo "REFUSED:PACK_FINGERPRINT_STALE pack=$HAVE_FP pin=$WANT_FP" >&2; exit 66
fi
QPACK="$PACK_ROOT/packs/$(pin qualification_pack)"
WANT_QFP="$(pin qualification_pack_fingerprint)"
[ -d "$QPACK" ] || { echo "REFUSED:QUALIFICATION_PACK_MISSING $QPACK" >&2; exit 66; }
HAVE_QFP="$(python3.11 "$ROOT/scripts/pack_fingerprint.py" "$QPACK")"
if [ "$HAVE_QFP" != "$WANT_QFP" ]; then
  echo "REFUSED:PACK_FINGERPRINT_STALE qualification pack=$HAVE_QFP pin=$WANT_QFP" >&2; exit 66
fi

# pack_content_digest: receipt.py's digest over the pack sources composed with the qualification pack.
WANT_PCD="$(pin pack_content_digest)"
HAVE_PCD="$(cd "$SCRATCH" && PYTHONDONTWRITEBYTECODE=1 python3.11 -c 'import sys; sys.path.insert(0, sys.argv[1]); import receipt; from pathlib import Path; print(receipt.pack_content_digest(Path(sys.argv[2]), (sys.argv[3],)))' "$PACK/runners" "$PACK" "$(pin qualification_pack)")"
if [ "$HAVE_PCD" != "$WANT_PCD" ]; then
  echo "REFUSED:PACK_CONTENT_DIGEST_STALE computed=$HAVE_PCD pin=$WANT_PCD" >&2; exit 66
fi

# artifact_pin_registry_sha256: sha256 of affidavit-wasm/registry/artifact-pin.json at affidavit_commit.
# Source: $ASH_AFFIDAVIT_REGISTRY_FILE, else git show of affidavit_commit from $AFFIDAVIT_REPO (default ~/affidavit).
WANT_APR="$(pin artifact_pin_registry_sha256)"
if [ -n "${ASH_AFFIDAVIT_REGISTRY_FILE:-}" ]; then
  [ -f "$ASH_AFFIDAVIT_REGISTRY_FILE" ] || { echo "consume.sh: registry file $ASH_AFFIDAVIT_REGISTRY_FILE missing" >&2; exit 65; }
  cp "$ASH_AFFIDAVIT_REGISTRY_FILE" "$SCRATCH/artifact-pin.json"
else
  AREPO="${AFFIDAVIT_REPO:-$HOME/affidavit}"
  git -C "$AREPO" show "$(pin affidavit_commit):affidavit-wasm/registry/artifact-pin.json" >"$SCRATCH/artifact-pin.json" 2>/dev/null \
    || { echo "consume.sh: no artifact pin registry source; set ASH_AFFIDAVIT_REGISTRY_FILE or AFFIDAVIT_REPO" >&2; exit 65; }
fi
HAVE_APR="$(shasum -a 256 "$SCRATCH/artifact-pin.json" | cut -d' ' -f1)"
if [ "$HAVE_APR" != "$WANT_APR" ]; then
  echo "REFUSED:ARTIFACT_PIN_REGISTRY_STALE computed=$HAVE_APR pin=$WANT_APR" >&2; exit 66
fi

# ext_pack_content_digest: same computation as render_extension.sh (files except fixture/, sorted, double sha256).
# Source: $ASH_AFFIDAVIT_EXT_PACK_ROOT, else $PACK_ROOT/packs/ash-extension-pack, else git archive of
# ext_pack_base_commit from $MARKETPLACE_REPO (default ~/ggen-marketplace).
XPACK="${ASH_AFFIDAVIT_EXT_PACK_ROOT:-$PACK_ROOT}/packs/$(pin ext_pack)"
if [ ! -d "$XPACK" ]; then
  XREPO="${MARKETPLACE_REPO:-$HOME/ggen-marketplace}"
  mkdir -p "$SCRATCH/xexport"
  git -C "$XREPO" archive "$(pin ext_pack_base_commit)" "packs/$(pin ext_pack)" 2>/dev/null | tar -x -C "$SCRATCH/xexport" 2>/dev/null \
    || { echo "consume.sh: no extension pack source; set ASH_AFFIDAVIT_EXT_PACK_ROOT or MARKETPLACE_REPO" >&2; exit 65; }
  XPACK="$SCRATCH/xexport/packs/$(pin ext_pack)"
fi
[ -d "$XPACK" ] || { echo "consume.sh: extension pack $XPACK missing" >&2; exit 65; }
WANT_XD="$(pin ext_pack_content_digest)"
HAVE_XD="$(cd "$XPACK" && find . -type f ! -path './fixture/*' | LC_ALL=C sort | xargs shasum -a 256 | shasum -a 256 | cut -d' ' -f1)"
if [ "$HAVE_XD" != "$WANT_XD" ]; then
  echo "REFUSED:EXT_PACK_DIGEST_MISMATCH pack=$HAVE_XD pin=$WANT_XD" >&2; exit 66
fi

# One binding graph = binding + contract (Turtle permits concatenation; prefixes repeat harmlessly).
cp "$ROOT/ontology/affidavit-binding.ttl" "$SCRATCH/binding.ttl"
cat "$ROOT/ontology/affidavit-contract.ttl" >> "$SCRATCH/binding.ttl"

WANT_GV="$(pin generator_version)"
GGEN_BIN="${GGEN:-}"
if [ -z "$GGEN_BIN" ]; then
  if command -v ggen >/dev/null 2>&1 && ggen --version 2>/dev/null | grep -qF "ggen $WANT_GV"; then
    GGEN_BIN="$(command -v ggen)"
  elif [ -n "$WANT_GV" ] && [ -x "/opt/homebrew/Cellar/ggen/$WANT_GV/bin/ggen" ]; then
    GGEN_BIN="/opt/homebrew/Cellar/ggen/$WANT_GV/bin/ggen"
  elif command -v /opt/homebrew/bin/ggen >/dev/null 2>&1 && /opt/homebrew/bin/ggen --version 2>/dev/null | grep -qF "ggen $WANT_GV"; then
    GGEN_BIN="/opt/homebrew/bin/ggen"
  else
    GGEN_BIN="$(command -v ggen || echo ggen)"
  fi
fi

GEN="$SCRATCH/out"
python3.11 "$PACK/runners/consume.py" --binding "$SCRATCH/binding.ttl" --out "$GEN" --ggen "$GGEN_BIN" >"$SCRATCH/consume.json"

# The contract digest the runner computed must equal the pinned contract_digest (nothing is written on refusal).
WANT_CD="$(pin contract_digest)"
HAVE_CD="$(python3.11 -c 'import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    print(json.load(fh)["contract_digest"])' "$SCRATCH/consume.json")"
if [ "$HAVE_CD" != "$WANT_CD" ]; then
  echo "REFUSED:CONTRACT_DIGEST_STALE computed=$HAVE_CD pin=$WANT_CD" >&2; exit 66
fi

DEST="${OUT:-$ROOT}"
mkdir -p "$DEST/lib/ash_affidavit" "$DEST/lib/mix/tasks" "$DEST/priv/affidavit"
G="$GEN/beam-host"
cp "$G/abi.ex"         "$DEST/lib/ash_affidavit/abi.ex"
cp "$G/wasm_config.ex" "$DEST/lib/ash_affidavit/wasm_config.ex"
cp "$G/engine_load.ex" "$DEST/lib/ash_affidavit/engine_load.ex"
cp "$G/host.ex"        "$DEST/lib/ash_affidavit/host.ex"
cp "$G/pool.ex"        "$DEST/lib/ash_affidavit/pool.ex"
cp "$G/vendor_task.ex" "$DEST/lib/mix/tasks/ash_affidavit.vendor.ex"
cp "$G/verify_task.ex" "$DEST/lib/mix/tasks/ash_affidavit.verify.ex"
cp "$GEN/MANIFEST.json" "$DEST/priv/affidavit/MANIFEST.json"
echo "consumed 8 files into $DEST"
