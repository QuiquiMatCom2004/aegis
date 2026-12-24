#!/usr/bin/env bash
# Instala el wheel propio de aegis (2.22.0+empresa.20261219) en ESTE equipo, con copia exacta de lo instalado
# y vuelta automática atrás si el servicio no arranca con la versión esperada.
#
# Se lanza desde una TERMINAL DE LA PERSONA, nunca desde una sesión de aegis: reiniciar el servicio mata a
# las sesiones que cuelgan de él y el script moriría a medias.
#
#   instalar-aegis-propio.sh --dry-run                      # solo comprueba, no cambia nada
#   instalar-aegis-propio.sh                                # instala (pide confirmación)
#   instalar-aegis-propio.sh --root ~/proyecto --unit aegis --port 8742 --restart-cmd 'sudo systemctl restart aegis'
#
# Opciones:
#   --wheel RUTA        wheel a instalar (por defecto el que está junto al script); exige --sha256 y deduce la versión del nombre
#   --sha256 HEX        SHA-256 esperado del wheel (por defecto el publicado en el plan)
#   --root RUTA         raíz con .aegis.yaml y .aegis/state (se detecta del `aegis serve` de tu usuario)
#   --port N            puerto del servidor (se detecta; si no, 8742)
#   --unit NOMBRE       unidad systemd (se detecta; si no hay, el reinicio lo haces tú a mano)
#   --restart-cmd CMD   en lugar de `sudo systemctl restart <unit>`
#   --yes               no pregunta (solo si ya has revisado --dry-run)
#   --dry-run           solo comprobaciones previas
#
# Atención: en un par de servidores enlazados hay que instalar el MISMO wheel en los dos, en la misma ventana
# (un servidor 2.22.0 y otro con este wheel no mantienen el enlace «trusted»: too_old / does not grant trusted).
set -uo pipefail

# Wheel por defecto (el publicado con este script). Con --wheel RUTA --sha256 HEX se instala otro:
# la versión esperada se saca del nombre del fichero (aegis_harness-<versión>-py3-none-any.whl).
VERSION_ESPERADA="2.22.0+empresa.20261219"
WHEEL_NOMBRE="aegis_harness-2.22.0+empresa.20261219-py3-none-any.whl"
AQUI="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$AQUI/$WHEEL_NOMBRE" ]; then WHEEL_DEFECTO="$AQUI/$WHEEL_NOMBRE"
else WHEEL_DEFECTO="$(cd "$AQUI/.." && pwd)/archivo/aegis-build/$WHEEL_NOMBRE"; fi
SHA_DEFECTO="85e34ec8b03ec12e0ecea2e33c0c5387cef6c8c5eb00782d140ebabd97cd6b1b"

wheel="$WHEEL_DEFECTO"; sha="$SHA_DEFECTO"; root=""; port=""; unit=""
wheel_dado=0; sha_dado=0
restart_cmd=""; yes=0; dry=0
while [ $# -gt 0 ]; do
  case "$1" in
    --wheel) wheel="$2"; wheel_dado=1; shift 2;;
    --sha256) sha="$2"; sha_dado=1; shift 2;;
    --root) root="$2"; shift 2;;
    --port) port="$2"; shift 2;;
    --unit) unit="$2"; shift 2;;
    --restart-cmd) restart_cmd="$2"; shift 2;;
    --yes) yes=1; shift;;
    --dry-run) dry=1; shift;;
    -h|--help) sed -n 2,26p "$0"; exit 0;;
    *) echo "opción desconocida: $1" >&2; exit 2;;
  esac
done
paso() { printf '\n== %s\n' "$*"; }
falla() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
# Un wheel distinto del de por defecto exige su SHA-256 explícito y fija la versión esperada.
if [ "$wheel_dado" = 1 ]; then
  [ "$sha_dado" = 1 ] || falla "con --wheel hay que pasar también --sha256 del wheel (sha256sum fichero.whl)"
  wheel="$(readlink -f "$wheel")"
  nombre="$(basename "$wheel")"
  case "$nombre" in
    aegis_harness-*-py3-none-any.whl) VERSION_ESPERADA="${nombre#aegis_harness-}"; VERSION_ESPERADA="${VERSION_ESPERADA%-py3-none-any.whl}";;
    *) falla "el nombre del wheel no es aegis_harness-<versión>-py3-none-any.whl: $nombre";;
  esac
fi
export PATH="$HOME/.local/bin:$PATH"

# Autodetección: el `aegis serve` de ESTE usuario (otros usuarios pueden tener el suyo).
pid="$(ps -u "$(id -un)" -o pid=,args= | awk '/[a]egis serve/ {print $1; exit}')"
if [ -n "$pid" ]; then
  args="$(ps -o args= -p "$pid")"
  [ -n "$port" ] || port="$(printf '%s' "$args" | sed -n 's/.*--port[ =]\([0-9]\+\).*/\1/p')"
  if [ -z "$root" ]; then
    root="$(printf '%s' "$args" | sed -n 's/.*--root[ =]\([^ ]\+\).*/\1/p')"
    [ -n "$root" ] || root="$(readlink "/proc/$pid/cwd" 2>/dev/null)"
    # sube hasta la carpeta que tiene .aegis.yaml
    d="$root"; while [ -n "$d" ] && [ "$d" != "/" ] && [ ! -f "$d/.aegis.yaml" ]; do d="$(dirname "$d")"; done
    [ -f "$d/.aegis.yaml" ] && root="$d"
  fi
  [ -n "$unit" ] || unit="$(ps -o unit= -p "$pid" | sed 's/\.service$//' | tr -d ' ')"
  case "$unit" in session-*|user@*|"") unit="";; esac
fi
[ -n "$port" ] || port=8742
if [ -z "$restart_cmd" ]; then
  if [ -n "$unit" ]; then restart_cmd="sudo systemctl restart $unit"
  else restart_cmd='read -r -p "REINICIA aegis ahora como lo haces siempre y pulsa Enter... " _'; fi
fi
[ -n "$root" ] || falla "no encuentro la raíz de aegis (carpeta con .aegis.yaml); pásala con --root"


health() { curl -fsS -o /dev/null --max-time 5 "http://127.0.0.1:$port/" 2>/dev/null; }
version_actual() { aegis --version 2>/dev/null | awk '{print $2}'; }
esperar_servicio() {
  local esperada="$1" i
  for i in $(seq 1 30); do
    if health && [ "$(version_actual)" = "$esperada" ]; then return 0; fi
    sleep 2
  done
  return 1
}

paso "1. Comprobaciones previas"
command -v uv >/dev/null || falla "uv no está en el PATH"
command -v aegis >/dev/null || falla "aegis no está en el PATH"
[ -f "$wheel" ] || falla "no existe el wheel: $wheel"
echo "$sha  $wheel" | sha256sum -c - || falla "el SHA-256 del wheel no coincide"
uv tool list 2>/dev/null | grep -q '^aegis-harness ' || falla "aegis no está instalado con 'uv tool' en este equipo (instalación distinta: instala a mano)"
tool_dir="$(uv tool dir 2>/dev/null)/aegis-harness"
[ -d "$tool_dir" ] || falla "no encuentro $tool_dir"
[ -f "$root/.aegis.yaml" ] || falla "no hay $root/.aegis.yaml (usa --root)"
if grep -Eq '^[[:space:]]*multi_user:' "$root/.aegis.yaml"; then
  falla ".aegis.yaml tiene un bloque multi_user: esta versión se niega a arrancar. Quítalo antes."
fi
state="$root/.aegis/state"
for m in daemon.lock daemon.sock workspace.json history_index.json comms; do
  [ -e "$state/$m" ] && falla "el estado contiene $m (árbol antiguo): esta versión se negaría a arrancar"
done
if [ -s "$state/tokens.json" ] && python3 - "$state/tokens.json" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if d.get("tokens") else 1)
EOF
then falla "tokens.json tiene tokens de miembros (modo multiusuario retirado): bórralos antes"; fi
echo "versión instalada: $(version_actual)   destino: $VERSION_ESPERADA"
echo "raíz: $root   puerto: $port   reinicio: $restart_cmd"

paso "2. Qué hay vivo (el reinicio lo corta)"
aegis call session_list 2>/dev/null | python3 -c '
import sys, json
try:
    d = json.load(sys.stdin)
except Exception:
    print("  no pude listar sesiones (aegis call necesita sesión); revisa a mano en la web"); sys.exit(0)
ss = d if isinstance(d, list) else d.get("sessions", [])
vivas = [s for s in ss if s.get("state") in ("working", "idle", "waiting")]
for s in ss:
    print("  ", s.get("handle"), s.get("state"))
print("  vivas (se cortarán):", len(vivas))
' || true
echo "  Cierra workflows y monitores que importen antes de seguir."

if [ "$dry" = 1 ]; then
  paso "Dry-run terminado: no se ha cambiado nada"
  exit 0
fi

if [ "$yes" != 1 ]; then
  printf '\n¿Instalar %s y reiniciar ahora? Escribe SI: ' "$VERSION_ESPERADA"
  read -r r; [ "$r" = "SI" ] || { echo "cancelado"; exit 1; }
fi

paso "3. Copia exacta de lo instalado (para volver atrás sin red)"
bak="$HOME/aegis-backup-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$bak" || falla "no pude crear $bak"
tar -C "$(dirname "$tool_dir")" -czf "$bak/aegis-harness-tool.tgz" aegis-harness || falla "falló la copia del entorno"
cp "$root/.aegis.yaml" "$bak/aegis.yaml" || falla "falló la copia de .aegis.yaml"
echo "copia en $bak (versión previa: $(version_actual))"
previa="$(version_actual)"

volver_atras() {
  paso "VUELTA ATRÁS a $previa"
  rm -rf "$tool_dir" && tar -C "$(dirname "$tool_dir")" -xzf "$bak/aegis-harness-tool.tgz" || { echo "no pude restaurar el entorno: restaura a mano desde $bak" >&2; exit 3; }
  cp "$bak/aegis.yaml" "$root/.aegis.yaml"
  bash -c "$restart_cmd"
  if esperar_servicio "$previa"; then echo "restaurado: aegis $previa activo"; else echo "OJO: no confirmo $previa tras restaurar; mira 'journalctl -u $unit'" >&2; fi
  exit 4
}

paso "4. Instalar el wheel"
uv tool install --force "$wheel" || volver_atras
[ "$(version_actual)" = "$VERSION_ESPERADA" ] || { echo "la versión instalada es $(version_actual), no $VERSION_ESPERADA" >&2; volver_atras; }

paso "5. Reiniciar y esperar"
bash -c "$restart_cmd" || volver_atras
esperar_servicio "$VERSION_ESPERADA" || { echo "el servicio no responde con $VERSION_ESPERADA en 60 s" >&2; volver_atras; }

paso "6. Resultado"
echo "aegis $(version_actual) activo en el puerto $port"
aegis doctor 2>&1 | tail -15 || true
echo
echo "Copia de seguridad: $bak (borra cuando estés tranquilo)."
echo "No pulses «Update» en la web: bajaría la versión de PyPI sobre este wheel."
