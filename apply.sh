#!/usr/bin/env bash
# Aplica los parches de patches/ sobre un checkout de aegis. Idempotente.
#   ./apply.sh [--dir RUTA_CHECKOUT] [--check] [--prune] [--status] [--build] [--skip LISTA]
#   (sin flags)  aplica en orden los parches que falten, con `git am --3way`
#   --check      no toca nada: dice qué parche está aplicado, falta o no encaja
#   --prune      lista los parches cuyo PR (en su .meta) ya está mergeado: bórralos de la rama
#   --status     como --check, y además muestra la versión de aegis instalada y la base del checkout
#   --skip LISTA omite parches por número: `--skip 0101-0105,0300` (rangos y números separados por comas).
#                Sirve para construir un wheel común sin los parches personales de un servidor.
#   --build      aplica lo que falte y construye un wheel 2.22.0+empresa.<fecha> en DIR/dist/
#                (EMPRESA_DATE=AAAAMMDD fija la fecha; necesita `uv`). No sube nada ni toca pyproject.toml
#                al terminar. Un mismo wheel debe instalarse en todos los servidores (enlace trusted).
# Un parche cuenta como aplicado si su `git patch-id --stable` ya está entre los
# commits recientes del checkout. Si uno no encaja: `git am --abort`, dice cuál
# y sale con código 1 sin dejar el árbol a medias.
# Requisitos: git, un checkout limpio de aegis, user.name/user.email de git configurados.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DIR="$PWD"; CHECK=0; PRUNE=0; STATUS=0; BUILD=0; SKIP=''; DEPTH="${APPLY_DEPTH:-600}"
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) DIR="$2"; shift;;
    --check) CHECK=1;;
    --prune) PRUNE=1;;
    --status) STATUS=1; CHECK=1;;
    --build) BUILD=1;;
    --skip) SKIP="$2"; shift;;
    -h|--help) sed -n 2,18p "$0"; exit 0;;
    *) echo "argumento desconocido: $1" >&2; exit 2;;
  esac
  shift
done
mapfile -t PATCHES < <(cd "$HERE/patches" && ls *.patch 2>/dev/null | sort)
[ "${#PATCHES[@]}" -gt 0 ] || { echo "no hay parches en $HERE/patches" >&2; exit 2; }

skipped() {  # $1 = nombre del parche; ¿su número cae en --skip?
  [ -n "$SKIP" ] || return 1
  n=$((10#${1%%-*})); IFS=, read -ra items <<< "$SKIP"
  for it in "${items[@]}"; do
    lo=$((10#${it%-*})); hi=$((10#${it#*-}))
    [ "$n" -ge "$lo" ] && [ "$n" -le "$hi" ] && return 0
  done
  return 1
}

meta() { sed -n "s/^$2=//p" "$HERE/patches/${1%.patch}.meta" 2>/dev/null | head -1; }

if [ "$PRUNE" = 1 ]; then
  n=0
  for p in "${PATCHES[@]}"; do
    pr=$(meta "$p" pr); num=$(printf '%s' "$pr" | sed -n 's/^#\([0-9]*\).*/\1/p')
    [ -n "$num" ] || continue
    repo=$(printf '%s' "$pr" | sed -n 's/.*(\(.*\)).*/\1/p'); repo="${repo:-syalia-srl/aegis}"
    st=$(gh pr view "$num" --repo "$repo" --json state --jq .state 2>/dev/null || echo "?")
    echo "$p  PR #$num: $st"
    [ "$st" = MERGED ] && { echo "  -> ya mergeado: borra este .patch y su .meta"; n=$((n+1)); }
  done
  echo "$n parche(s) para podar"; exit 0
fi

git -C "$DIR" rev-parse --git-dir >/dev/null 2>&1 || { echo "$DIR no es un checkout git" >&2; exit 2; }
if [ "$CHECK" = 0 ] && [ -n "$(git -C "$DIR" status --porcelain --untracked-files=no)" ]; then
  echo "el árbol de $DIR tiene cambios sin commit: limpia antes de aplicar" >&2; exit 2
fi
git -C "$DIR" am --show-current-patch >/dev/null 2>&1 && { echo "hay un git am a medias en $DIR" >&2; exit 2; }

if [ "$STATUS" = 1 ]; then
  echo "aegis instalado: $(command -v aegis >/dev/null 2>&1 && aegis --version 2>&1 | head -1 || echo 'no hay comando aegis')"
  echo "checkout $DIR: $(git -C "$DIR" rev-parse --short HEAD) $(git -C "$DIR" log -1 --format=%s | cut -c1-60)"
fi

# patch-ids de lo ya presente
PRESENT=$(mktemp); trap 'rm -f "$PRESENT"' EXIT
git -C "$DIR" log -p -n "$DEPTH" --no-merges 2>/dev/null | git patch-id --stable | cut -d' ' -f1 | sort -u > "$PRESENT"

applied=0; todo=0; done_=0
for p in "${PATCHES[@]}"; do
  if skipped "$p"; then echo "[omitido] $p"; continue; fi
  pid=$(git patch-id --stable < "$HERE/patches/$p" | cut -d' ' -f1)
  if grep -qx "$pid" "$PRESENT"; then
    echo "[ya aplicado] $p"; applied=$((applied+1)); continue
  fi
  todo=$((todo+1))
  if [ "$CHECK" = 1 ]; then
    # Se prueba sobre un índice temporal para no tocar nada.
    if git -C "$DIR" apply --check --3way "$HERE/patches/$p" 2>/dev/null; then echo "[falta, aplicable] $p"
    else echo "[falta, NO encaja aquí (¿depende de otro parche?)] $p"; fi
    continue
  fi
  if git -C "$DIR" am --3way "$HERE/patches/$p" >/dev/null 2>"$PRESENT.err"; then
    echo "[aplicado] $p"; done_=$((done_+1))
  else
    git -C "$DIR" am --abort >/dev/null 2>&1 || true
    echo "[CONFLICTO] $p" >&2; sed 's/^/  /' "$PRESENT.err" | tail -8 >&2; rm -f "$PRESENT.err"
    echo "$done_ aplicado(s) antes del fallo; el parche que falla se ha deshecho (git am --abort)." >&2
    exit 1
  fi
  rm -f "$PRESENT.err"
done
echo "total ${#PATCHES[@]}: $applied ya estaban, $todo faltaban, $done_ aplicados ahora"

if [ "$BUILD" = 1 ] && [ "$CHECK" = 0 ]; then
  command -v uv >/dev/null 2>&1 || { echo "--build necesita uv" >&2; exit 2; }
  base=$(sed -n 's/^version = "\([^"+]*\).*/\1/p' "$DIR/pyproject.toml" | head -1)
  [ -n "$base" ] || { echo "no encuentro la versión en $DIR/pyproject.toml" >&2; exit 2; }
  ver="$base+empresa.${EMPRESA_DATE:-$(date +%Y%m%d)}"
  sed -i "0,/^version = \".*\"/s//version = \"$ver\"/" "$DIR/pyproject.toml"
  rc=0; (cd "$DIR" && uv build --wheel --out-dir dist >/dev/null) || rc=$?
  git -C "$DIR" checkout -- pyproject.toml
  [ "$rc" = 0 ] || { echo "uv build falló (código $rc)" >&2; exit "$rc"; }
  w=$(ls -t "$DIR"/dist/*.whl | head -1)
  echo "wheel: $w"; echo "sha256: $(sha256sum "$w" | cut -d' ' -f1)"
fi
