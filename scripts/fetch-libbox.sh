#!/usr/bin/env bash
# §104 — скачивает ядро sing-box-lx (libbox.aar) из GitHub Releases форка
# Leadaxe/sing-box-lx с проверкой SHA256.
#
# Версия пинится в app/android/libbox.version (single source of truth для
# local + CI). Override: ./scripts/fetch-libbox.sh v1.13.13-lx.N
#
# Идемпотентен: если в libs/ уже лежит AAR той же версии (маркер
# .libbox.version) — выходит сразу. Используется build-local-apk.sh и CI
# (ci.yml → jobs android и kotlin → "Fetch sing-box-lx core").
#
# Выпуск ядра ещё не вышел, а app/android/libbox.run есть («<версия> <номер
# прогона> <sha256>», первая строка) — AAR берётся из артефакта этого прогона
# форка через gh (на CI нужен GH_TOKEN). Выпуск появился — берётся он.

set -euo pipefail
cd "$(dirname "$0")/.."

REPO="Leadaxe/sing-box-lx"
VER="${1:-$(tr -d '[:space:]' < app/android/libbox.version)}"
DEST="app/android/app/libs"
AAR="libbox-${VER#v}.aar"
BASE_URL="https://github.com/$REPO/releases/download/$VER"

# sha256sum (linux/CI) или shasum -a 256 (macOS).
if command -v sha256sum >/dev/null 2>&1; then
  SHACMD="sha256sum"
else
  SHACMD="shasum -a 256"
fi

RUN_FILE="app/android/libbox.run"
RUN_ID=""
MARK="$VER"
if [ -f "$RUN_FILE" ] && ! curl -fsSL -o /dev/null "$BASE_URL/SHA256SUMS" 2>/dev/null; then
  read -r RUN_VER RUN_ID RUN_SHA < "$RUN_FILE"
  [ "$RUN_VER" = "$VER" ] || { echo "✗ $RUN_FILE is for $RUN_VER, not $VER" >&2; exit 1; }
  # Своя метка: после выпуска той же версии пробный AAR скачается заново.
  MARK="$VER run $RUN_ID"
fi

if [ -f "$DEST/libbox.aar" ] && [ -f "$DEST/.libbox.version" ] \
   && [ "$(cat "$DEST/.libbox.version")" = "$MARK" ]; then
  echo "✓ libbox.aar already $MARK — skipping"
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [ -n "$RUN_ID" ]; then
  echo "→ $VER is not released, fetching the AAR of $REPO run $RUN_ID"
  # Выпускной прогон кладёт AAR в dist-android, пробный — в android-aar-*;
  # имя файла у них разное, поэтому нужный находит сумма.
  gh run download "$RUN_ID" -R "$REPO" -p 'dist-android' -p 'android-aar-*' -D "$TMP"
  FOUND=""
  while IFS= read -r f; do
    if [ "$($SHACMD "$f" | cut -d' ' -f1)" = "$RUN_SHA" ]; then FOUND="$f"; fi
  done < <(find "$TMP" -name '*.aar')
  [ -n "$FOUND" ] || { echo "✗ no AAR with sha256 $RUN_SHA in run $RUN_ID" >&2; exit 1; }
  mkdir -p "$DEST"
  mv "$FOUND" "$DEST/libbox.aar"
  printf '%s' "$MARK" > "$DEST/.libbox.version"
  echo "✅ $DEST/libbox.aar ← $MARK"
  exit 0
fi

echo "→ Fetching $AAR ($REPO @ $VER)"

curl -fsSL --retry 3 -o "$TMP/$AAR" "$BASE_URL/$AAR"
curl -fsSL --retry 3 -o "$TMP/SHA256SUMS" "$BASE_URL/SHA256SUMS"

(
  cd "$TMP"
  grep -E "  ?$AAR\$" SHA256SUMS > expected.sum
  $SHACMD -c expected.sum
)

mkdir -p "$DEST"
mv "$TMP/$AAR" "$DEST/libbox.aar"
printf '%s' "$VER" > "$DEST/.libbox.version"
echo "✅ $DEST/libbox.aar ← $VER"
