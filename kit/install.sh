#!/usr/bin/env bash
# install.sh — Instala el kit saneado en CLAUDE_HOME (idempotente, con backup).
# Plataforma: Linux / WSL2 unicamente (ver kit/docs/02-install.md).
# Uso: [CLAUDE_HOME=$HOME/.claude] bash install.sh
#      bash install.sh --enable-secrets-layer2   (activa la Capa 2 de secretos
#      en el repo git DESDE el que se invoca; opt-in, por repositorio)
set -euo pipefail
usage() {
  printf '%s\n' 'Uso: bash install.sh [--apply | --plan | --enable-secrets-layer2 | --help | -h] [--con PIEZA[,PIEZA...]] [--sin-python]' \
    '  sin argumentos: instala solo el nucleo; muestra un plan si CLAUDE_HOME es un repo con remoto.' \
    '  --apply: aplica la instalacion.' \
    '  --plan: prepara el plan sin modificar CLAUDE_HOME.' \
    '  --enable-secrets-layer2: activa la capa 2 en el repo actual.' \
    '  --con: instala ademas piezas opcionales: esenciales (plugin de skills), revisores (agentes silent-failure-hunter y pr-test-analyzer), skills-extra (skills verification-before-completion y retro), cockpit (mod de Claude Code y lanzador con plugins), sandbox (clave sandbox estricta en settings.json; corta git push por SSH y la red privada).' \
    '         Lo opcional que ya estaba instalado se conserva y se sigue actualizando.' \
    '  --sin-cockpit: sin efecto (el cockpit ya no se instala por defecto); se acepta por compatibilidad.' \
    '  --sin-python: sigue sin python3 aun sabiendo que Sentinel, write-guard, stale-read-guard y efectividad quedan apagados.' \
    '  --help, -h: muestra esta ayuda sin instalar.'
}
MODE_ARG=""; SIN_COCKPIT=0; SIN_PYTHON=0; CON=""; CON_PENDIENTE=0
for arg in "$@"; do
  if [ "$CON_PENDIENTE" -eq 1 ]; then
    [ -n "${arg//[ ,]/}" ] || { printf '%s\n' 'Error: --con exige una o varias piezas separadas por comas.' >&2; usage >&2; exit 64; }
    CON="$CON ${arg//,/ }"; CON_PENDIENTE=0; continue
  fi
  case $arg in
    --help|-h)
      if (( $# > 1 )); then printf '%s\n' 'Error: --help no se combina con otras opciones.' >&2; usage >&2; exit 64; fi
      usage; exit 0 ;;
    --apply|--plan|--enable-secrets-layer2)
      if [ -n "$MODE_ARG" ]; then printf '%s\n' 'Error: se admite como maximo una de --apply, --plan y --enable-secrets-layer2.' >&2; usage >&2; exit 64; fi
      MODE_ARG=$arg ;;
    --con) CON_PENDIENTE=1 ;;
    --sin-cockpit) SIN_COCKPIT=1 ;;
    --sin-python)  SIN_PYTHON=1 ;;
    *) printf 'Error: argumento no reconocido: %s\n' "$arg" >&2; usage >&2; exit 64 ;;
  esac
done
if [ "$CON_PENDIENTE" -eq 1 ]; then printf '%s\n' 'Error: --con exige una o varias piezas separadas por comas.' >&2; usage >&2; exit 64; fi
if [ "$MODE_ARG" = "--enable-secrets-layer2" ] && (( $# > 1 )); then
  printf '%s\n' 'Error: --enable-secrets-layer2 no admite otras opciones.' >&2; usage >&2; exit 64
fi
if [ "$SIN_COCKPIT" -eq 1 ]; then printf '%s\n' 'Aviso: --sin-cockpit ya no hace falta: el cockpit solo se instala con --con cockpit.' >&2; fi
KIT="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=SCRIPTDIR/opcional.sh
. "$KIT/opcional.sh"
for p in $CON; do
  case " $PIEZAS_OPCIONALES " in *" $p "*) ;; *) printf 'Error: pieza desconocida: %s (opcionales: %s)\n' "$p" "$PIEZAS_OPCIONALES" >&2; usage >&2; exit 64 ;; esac
done
CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
GITLEAKS_VERSION="8.30.1"

# --- SHA-256 de gitleaks, fijados en ESTE repo (no en la red) ---------------
# Ancla de confianza: el fichero gitleaks_${GITLEAKS_VERSION}_checksums.txt
# que publica la release protege contra corrupcion en transito, pero lo sirve
# el mismo host que el tarball -- quien pueda comprometer uno puede servir el
# otro a juego. Fijar el hash aqui, versionado y revisable en un PR, mueve el
# ancla fuera de lo que la red sirva ese dia. Obtenidos y verificados a mano
# contra la release oficial v8.30.1 (ver CONTRIBUTING.md, "Actualizar
# gitleaks", para el proceso de refrescarlos en el proximo bump de version).
GITLEAKS_SHA256_LINUX_X64="551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb"
GITLEAKS_SHA256_LINUX_ARM64="e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080"

# --- Puerta de plataforma ---------------------------------------------------
# Solo Linux/WSL2: es lo unico que prueba la CI de este repo
# (.github/workflows/ci.yml). No se promete un soporte (macOS, Windows
# nativo) que no se puede demostrar con un pipeline real. No es un fallo
# tuyo. Ver kit/docs/02-install.md.
os="$(uname -s)"
if [ "$os" != "Linux" ]; then
  cat >&2 <<EOF
==> Plataforma no soportada: $os

Este kit solo soporta Linux y WSL2 (Windows Subsystem for Linux): es lo
unico que prueba la CI de este repo (.github/workflows/ci.yml), y no se
quiere prometer un soporte que no se puede demostrar con un pipeline real.
No es un fallo tuyo, es una politica deliberada.

Si estas en Windows, instala WSL2 y corre este instalador dentro de tu
distribucion Linux (no en PowerShell/cmd). Detalle en kit/docs/02-install.md.
EOF
  exit 1
fi
if [ -n "${WSL_DISTRO_NAME:-}" ] || grep -qi microsoft /proc/version 2>/dev/null; then
  echo "==> Detectado WSL2 (${WSL_DISTRO_NAME:-distro desconocida}). Soportado igual que Linux nativo."
fi

# --- Puerta de dependencia: jq ----------------------------------------------
# jq no es opcional: los cinco guards de Bash leen el comando del payload de
# PreToolUse con jq, y fallan en CERRADO si no esta (deniegan en vez de permitir
# en silencio). Instalar sin jq dejaria un kit que bloquea cada comando de Bash,
# asi que se para aqui, antes de escribir nada, y con la orden que lo arregla.
if ! command -v jq >/dev/null 2>&1; then
  cat >&2 <<EOF
==> Falta jq, y este kit lo necesita.

Los cinco guards de Bash (block-dangerous-commands, branch-guard,
destructive-guard, secret-guard, bash-write-guard) leen el comando con jq. Sin jq no pueden
decidir, y fallan en cerrado: DENIEGAN todo comando de Bash. Instalarlo asi
te dejaria Claude Code bloqueado, asi que no se instala nada.

Instala jq y repite:

  sudo apt install jq      # Debian / Ubuntu / WSL2
  sudo dnf install jq      # Fedora
  sudo pacman -S jq        # Arch
  brew install jq          # macOS (el instalador solo corre en Linux/WSL2, pero jq se pide igual en tu Mac de trabajo)
EOF
  exit 1
fi

# --- Puertas de dependencia: git, bash >= 5 y python3 ------------------------
# Tambien en --plan: que el plan salga limpio y --apply falle despues es peor que fallar pronto.
# git y bash >= 5: los hooks y los CLIs los usan; sin ellos no hay kit, asi que se para.
if ! command -v git >/dev/null 2>&1; then
  cat >&2 <<EOF
==> Falta git, y este kit lo necesita (los guards de rama y los hooks de estado lo llaman).

  sudo apt install git     # Debian / Ubuntu / WSL2
  brew install git         # macOS
EOF
  exit 1
fi
if [ "${BASH_VERSINFO[0]:-0}" -lt 5 ]; then
  cat >&2 <<EOF
==> Hace falta bash >= 5 y este es ${BASH_VERSION:-desconocido}: los hooks usan funciones de bash 5.

  sudo apt install bash    # Debian / Ubuntu / WSL2 (ya viene >= 5)
  brew install bash        # macOS (trae la 3.2): luego lanza el instalador con el bash nuevo
EOF
  exit 1
fi
# python3 no para la instalacion por si solo, pero SIN el cuatro capas se apagan en silencio (optional-hook.sh
# sale 0 si no hay interprete): se dice en grande y se exige --sin-python para seguir sabiendolo.
if ! command -v python3 >/dev/null 2>&1 && [ ! -x "$HOME/.venvs/tools/bin/python3" ]; then
  cat >&2 <<EOF
==> ATENCION: falta python3.
    Sin python3 quedan APAGADAS, sin avisar en cada sesion, estas capas del kit:
      - Sentinel (preflight de comandos y rutas sensibles)
      - write-guard (escrituras a ficheros protegidos)
      - stale-read-guard (ediciones sobre lecturas viejas)
      - efectividad (las cifras de uso real)
    Instala python3 y repite:

      sudo apt install python3     # Debian / Ubuntu / WSL2
      brew install python3         # macOS

    Si aun asi quieres instalar el kit con esas capas apagadas, repite el mismo comando
    anadiendo --sin-python:
      bash install.sh --apply --sin-python
EOF
  if [ "$SIN_PYTHON" -ne 1 ]; then exit 1; fi
  echo "==> --sin-python: se continua SIN python3; las capas de arriba no protegeran nada hasta que lo instales." >&2
fi

# --- Subcomando: activar la Capa 2 de secretos en el repo actual ------------
# core.hooksPath es config POR REPOSITORIO. install.sh nunca la toca por su
# cuenta: modificar la config de git de un repo que el usuario no ha nombrado
# explicitamente es exactamente el tipo de accion invasiva que hace que se
# desinstale una herramienta. Este subcomando es opt-in y explicito: solo
# actua si lo invocas tu mismo, estando dentro del repo que quieres proteger.
# Ver kit/docs/05-security.md para el razonamiento completo.
if [ "$MODE_ARG" = "--enable-secrets-layer2" ]; then
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "==> --enable-secrets-layer2 debe ejecutarse DENTRO del repo git que quieres proteger." >&2
    exit 1
  fi
  if [ ! -x "$CLAUDE_HOME/hooks/git/pre-commit" ]; then
    echo "==> Falta $CLAUDE_HOME/hooks/git/pre-commit. Instala primero el kit: bash $KIT/install.sh" >&2
    exit 1
  fi
  git config core.hooksPath "$CLAUDE_HOME/hooks/git"
  echo "==> Capa 2 de secretos activada en $(git rev-parse --show-toplevel) -> core.hooksPath=$CLAUDE_HOME/hooks/git"
  exit 0
fi

# --- Modo diff-first: CLAUDE_HOME es un repo git ajeno con remoto ----------
# Si $CLAUDE_HOME es en si mismo un repositorio git con al menos un remoto
# configurado, se asume que es un repo de configuracion propio del usuario
# (p.ej. un "claude-config-private") y nunca se escribe encima sin que el
# usuario lo vea: se genera aparte el arbol que se instalaria y se muestra
# el diff contra lo instalado. --apply fuerza la escritura real; --plan
# fuerza el modo diff aunque CLAUDE_HOME no sea un repo git (util en tests).
is_git_repo_with_remote() {
  git -C "$CLAUDE_HOME" rev-parse --git-dir >/dev/null 2>&1 || return 1
  [ -n "$(git -C "$CLAUDE_HOME" remote 2>/dev/null)" ]
}

MODE_APPLY=0
MODE_PLAN=0
case "$MODE_ARG" in
  --apply) MODE_APPLY=1 ;;
  --plan)  MODE_PLAN=1 ;;
esac

# Piezas opcionales (opcional.sh): solo se instalan las pedidas con --con. Una actualizacion NUNCA retira en silencio lo
# que ya hay: lo opcional ya instalado se trata como pedido (se sigue actualizando) y se dice en CONSERVADAS.
SEL=" "; CONSERVADAS=""
for p in $CON; do case "$SEL" in *" $p "*) ;; *) SEL="$SEL$p " ;; esac; done
for p in $PIEZAS_OPCIONALES; do
  case "$SEL" in *" $p "*) continue ;; esac
  if pieza_instalada "$CLAUDE_HOME" "$p"; then SEL="$SEL$p "; CONSERVADAS="$CONSERVADAS $p"; fi
done
seleccionada() { case "$SEL" in *" $1 "*) return 0 ;; esac; return 1; }
aviso_conservadas() {
  local p
  for p in $CONSERVADAS; do
    echo "==> conservado (ya estaba instalado): $p. Para quitarlo: bash ${KIT%/*}/uninstall.sh --kit --pieza $p --apply"
  done
}
aviso_opcionales() {
  local p no=""
  for p in $PIEZAS_OPCIONALES; do seleccionada "$p" || no="$no $p"; done
  [ -z "$no" ] || echo "==> opcional, no instalado:$no (se pide con: bash $KIT/install.sh --con <pieza>)"
}

# Lo que el kit escribe de verdad (no los symlinks omitidos): de ahi sale .kit-manifest, que uninstall.sh --kit usa.
INSTALLED=()
# Lo que la persona apago a proposito consta en $CLAUDE_HOME/.kit-desactivados (una linea por script o ruta, como lo ve
# doctor.sh). La lista NUNCA quita nada: solo evita volver a anadir lo que falta (una entrada de hook que no esta en
# settings.json, un fichero que no esta en disco). Lo que ya esta cableado o existe se trata como siempre: basta una linea
# en un fichero sin proteger para que, si no, la siguiente actualizacion apagara un guard. Los nombres se comparan sin el
# prefijo hooks/ o sentinel/ (`hooks/x.sh` y `x.sh` son lo mismo), igual que en doctor.sh.
KIT_BASE=""
desact_nombre() { REPLY="${1#hooks/}"; REPLY="${REPLY#sentinel/}"; }
desactivados_lista() {
  local l
  [ -f "$CLAUDE_HOME/.kit-desactivados" ] || return 0
  while IFS= read -r l || [ -n "$l" ]; do
    case "$l" in ''|[[:space:]]*|'#'*) continue ;; esac
    desact_nombre "$l"; printf '%s\n' "$REPLY"
  done < "$CLAUDE_HOME/.kit-desactivados"
}
desactivado() {  # ruta relativa
  local l; desact_nombre "$1"; local n="$REPLY"
  while IFS= read -r l; do [ "$l" = "$n" ] && return 0; done < <(desactivados_lista)
  return 1
}
aviso_desactivados() {
  local d; d="$(desactivados_lista)"; d="${d//$'\n'/ }"
  [ -n "$d" ] || return 0
  echo "==> desactivado por ti (consta en .kit-desactivados; solo evita recrear lo que falta, no quita nada): $d"
}
install_file() {  # src dst
  local src="$1" dst="$2" pz
  if pz="$(opcional_de "${dst#"${KIT_BASE:-$CLAUDE_HOME}"/}")" && ! seleccionada "$pz"; then return 0; fi
  if [ ! -e "$dst" ] && [ ! -L "$dst" ] && desactivado "${dst#"${KIT_BASE:-$CLAUDE_HOME}"/}"; then
    echo "   no se copia (desactivado por ti): ${dst#"${KIT_BASE:-$CLAUDE_HOME}"/}"
    return 0
  fi
  # Un symlink suele apuntar a otro repo (skills proyectadas): cp escribiria a traves de el.
  if [ -L "$dst" ]; then
    echo "   omitido (symlink, no se toca): ${dst#"$CLAUDE_HOME"/}"
    return 0
  fi
  if [ -f "$dst" ] && ! cmp -s "$src" "$dst"; then
    mkdir -p "$(dirname "$BK/${dst#"$CLAUDE_HOME"/}")"
    cp -p "$dst" "$BK/${dst#"$CLAUDE_HOME"/}"
    echo "   backup: ${dst#"$CLAUDE_HOME"/}"
  fi
  # Atomico (tmp en el mismo directorio + mv): un hook que arranca durante la copia no lee un guard truncado.
  cp -p "$src" "$dst.tmp.$$" && mv -f "$dst.tmp.$$" "$dst"
  INSTALLED+=("$dst")
}

# settings.json NO se reemplaza si ya existe: se fusiona. Regla, y es deliberada:
#   - `hooks`      -> por PROPIETARIO. Las entradas que nombran un script del kit (los que cablea
#     la plantilla y los que retiro) las pone el kit; las demas son tuyas y quedan detras de las
#     suyas. En bloque, la reinstalacion del 21-oct borro en silencio un PostCompact ajeno.
#   - `permissions`-> UNION. Nunca se pierde un deny (seguridad) ni un allow (tu trabajo).
#     Salvo `permissions.disableBypassPermissionsMode`, que queda en "disable" siempre: con la
#     union ganaba tu valor, y un "" previo dejaba el modo sin permisos al alcance.
#   - `env`        -> tus claves ganan, y las nuevas del kit se anaden.
#   - `extraKnownMarketplaces` -> en las entradas del kit, el `source` es del KIT: su ref sigue a VERSION.
#     Con la tuya vieja, `marketplace add <repo>@v<VERSION>` falla y el cockpit sigue a main, por delante
#     de ~/.claude/bin. El resto de la entrada (autoUpdate) y tus otros marketplaces, intactos.
#   - todo lo demas (model, statusLine, theme, enabledPlugins...) -> lo tuyo, intacto. La
#     statusLine y el tema oscuro del kit solo llegan a quien no tenia los suyos.
# Por que existe esto: reemplazar el fichero entero borraba en silencio el ajuste personal.
# Medido en una maquina real al reinstalar: se perdieron ENABLE_TOOL_SEARCH (que vale ~30k de
# contexto por sesion), ANTHROPIC_MODEL con el sufijo de la ventana de 1M,
# CLAUDE_CODE_AUTO_COMPACT_WINDOW y tres limites mas. Habia backup, pero un backup que hay que
# descubrir no es una salvaguarda: es una autopsia.
RETIRADOS="nucleo-gate.sh stop-context-gauge.sh post-compact-check.sh session-start-clear.sh session-start-compact.sh"
retirado_publicado() {  # fichero nombre: su suma es la de una version publicada del hook
  grep -qxF "$(sha256sum < "$1" | cut -d' ' -f1)  $2" "$KIT/hooks-retirados.sha256"
}
retirados_rutas() {  # agentes y skills retirados: las lineas de hooks-retirados.sha256 cuyo nombre lleva barra
  awk -F'  ' '$0 !~ /^#/ && $2 ~ /\// {print $2}' "$KIT/hooks-retirados.sha256" | LC_ALL=C sort -u
}
ruta_propia() {  # rel: ningun tramo de la ruta bajo $CLAUDE_HOME es un symlink (carpeta de skill proyectada desde otro repo)
  [ "$(cd "$CLAUDE_HOME/$(dirname "$1")" 2>/dev/null && pwd -P)" = "$(cd "$CLAUDE_HOME" && pwd -P)/$(dirname "$1")" ]
}
install_settings() {  # src dst
  local src="$1" dst="$2" tmp real name conserva=() r off=() l w
  # Nombres de script de la lista que NO estan cableados ya en el settings.json actual: solo esos se dejan sin cablear.
  # Los que siguen cableados se quedan (la lista no descablea) y se dice.
  w=" "; [ -f "$dst" ] && w=" $(jq -r '[.hooks? // {} | .. | .command? | strings | splits(" +") | gsub("\""; "") | sub(".*/"; "")] | unique | join(" ")' "$dst" 2>/dev/null || true) "
  while IFS= read -r l; do
    l="${l##*/}"
    case "$w" in
      *" $l "*) echo "   AVISO: $l consta como desactivado pero sigue cableado: no se toca" >&2 ;;
      *) off+=("$l") ;;
    esac
  done < <(desactivados_lista)
  # Un retirado cuyo script existe y no es una version publicada lo editó la persona o es suyo: su entrada se queda.
  for r in $RETIRADOS; do
    if [ -f "$(dirname "$dst")/hooks/$r" ] && ! retirado_publicado "$(dirname "$dst")/hooks/$r" "$r"; then
      conserva+=("$r"); echo "   AVISO: se conserva la entrada de settings.json de hooks/$r: el script no es una version publicada del kit (editado o tuyo)" >&2
    fi
  done
  # Sin fichero previo no hay nada que fusionar. El caso "sin jq" ya no llega hasta aqui:
  # la puerta de dependencia del principio aborta antes, sin tocar tu settings.json.
  if [ ! -f "$dst" ]; then
    install_file "$src" "$dst"; return
  fi
  if ! jq empty "$dst" 2>/dev/null; then
    echo "   AVISO: $dst no es JSON valido; se reemplaza con backup" >&2
    install_file "$src" "$dst"; return
  fi
  # El temporal va en el MISMO directorio que $dst para que el mv de abajo sea un rename
  # atomico (no cruza sistemas de ficheros): un fallo a mitad del cp anterior dejaba tu
  # settings.json truncado, y no hay medio settings.json que valga.
  # Un settings.json enlazado (p.ej. a un repo propio) se fusiona A TRAVES del enlace y el
  # enlace se conserva: el mv de abajo sobre el enlace lo sustituia por un fichero regular.
  name="${dst#"$CLAUDE_HOME"/}"; real="$dst"
  [ -L "$dst" ] && real="$(readlink -f "$dst")"
  tmp="$(mktemp "$real.XXXXXX")"
  # Un hook es del kit si su comando es un script de .claude/{hooks,sentinel}/ que cablea la plantilla
  # (optional-hook.sh solo envuelve: no cuenta) o que el kit retiro, a secas o tras un interprete o
  # optional-hook.sh con sus flags. Asi caen las formas antiguas de sus guards; un comando con algo mas
  # (`mio.sh && ...guard.sh`) es tuyo y se queda: un duplicado se ve en doctor, una perdida no. Lo que
  # no tiene forma de hook (un evento que no es lista, un grupo sin `hooks`) se descarta y queda en el backup.
  if jq -s --argjson conserva "$(jq -nc '$ARGS.positional' --args "${conserva[@]}")" \
         --argjson off "$(jq -nc '$ARGS.positional' --args "${off[@]}")" '
      .[0] as $kit | .[1] as $old |
      def quitar_off: with_entries(.value |= (if type == "array" then [.[] | if (type == "object" and (.hooks | type) == "array")
          then (.hooks |= map(select((type == "object" and ([(.command | strings // "") | splits(" +") | gsub("[\"]"; "") | sub(".*/"; "")]
                                       | any(.[]; . as $t | $off | index($t) != null))) | not))) | select(.hooks | length > 0)
          else . end] else . end))
        | with_entries(select((.value | type) != "array" or (.value | length) > 0));
      (([$kit.hooks // {} | .. | .command? // empty | splits(" +") | gsub("[\"\u0027]"; "") | select(test("\\.claude/(hooks|sentinel)/")) | sub(".*/"; "")]
        - ["optional-hook.sh"] + ["smart_approve.py", "preflight.sh", "stop-session-summary.sh", "nucleo-gate.sh", "stop-context-gauge.sh", "post-compact-check.sh", "session-start-clear.sh", "session-start-compact.sh"] | unique) - $conserva) as $suyos |
      def propio: ("/" + .) as $t | any($suyos[]; . as $s | $t | endswith("/.claude/hooks/" + $s) or endswith("/.claude/sentinel/" + $s));
      def del_kit: [(.command | strings // "") | splits(" +") | gsub("[\"\u0027]"; "") | select(length > 0)]
        | any(.[]; propio) and all(.[]; propio or startswith("-") or (sub(".*/"; "") | test("^(optional-hook\\.sh|python[0-9.]*|bash|sh)$")));
      ($kit + $old)
      | .env = (($kit.env // {}) + ($old.env // {}))
      | .hooks = (reduce (($old.hooks | objects) // {} | to_entries[] | select(.value | type == "array")) as $e (($kit.hooks // {} | quitar_off);
            .[$e.key] = ((.[$e.key] // []) + [$e.value[] | objects | select(.hooks | type == "array")
              | .hooks |= map(select(type == "object" and (del_kit | not))) | select(.hooks | length > 0)]))
          | with_entries(select(.value | length > 0)))
      | .permissions = ((($kit.permissions // {}) + ($old.permissions // {}))
          | .allow = (($kit.permissions.allow // []) + (($old.permissions.allow // []) - ($kit.permissions.allow // [])))
          | .deny  = (($kit.permissions.deny  // []) + (($old.permissions.deny  // []) - ($kit.permissions.deny  // []))))
      | .permissions.disableBypassPermissionsMode = "disable"
      | if $kit.extraKnownMarketplaces then
          .extraKnownMarketplaces = (reduce ($kit.extraKnownMarketplaces | to_entries[]) as $m
            (($old.extraKnownMarketplaces // {}); .[$m.key] = ((.[$m.key] // {}) + $m.value))) else . end
    ' "$src" "$real" > "$tmp" && jq empty "$tmp" 2>/dev/null; then
    if ! cmp -s "$tmp" "$real"; then
      mkdir -p "$(dirname "$BK/$name")"
      cp -p "$real" "$BK/$name"
      echo "   backup: $name (fusionado: hooks del kit mas los tuyos, permisos unidos, tu env y tu model intactos)"
      if jq -e '.permissions.disableBypassPermissionsMode | . != null and . != "disable"' "$real" >/dev/null 2>&1; then
        echo "   permissions.disableBypassPermissionsMode: tu valor se sustituye por \"disable\" (gana el kit)"
      fi
      chmod --reference="$real" "$tmp"
      mv "$tmp" "$real"
    fi
    rm -f "$tmp"
  else
    rm -f "$tmp"
    echo "   AVISO: la fusion de settings.json fallo; se deja el tuyo intacto" >&2
  fi
}

# Lo que cablean las piezas opcionales elegidas (opcional-settings.json), sobre el settings.json ya fusionado: sus
# hooks delante de los demas (si ya estaban cableados, por nombre de script, se recolocan delante: la fusion los deja
# detras al actualizar), y sus plugins sin pisar un valor tuyo. Idempotente; el backup, si no hay ya uno de este settings.json en esta pasada.
aplicar_opcional_settings() {  # settings.json
  local dst="$1" p tmp real name
  [ -f "$dst" ] && jq empty "$dst" 2>/dev/null || return 0
  name="${dst#"${KIT_BASE:-$CLAUDE_HOME}"/}"; real="$dst"
  [ -L "$dst" ] && real="$(readlink -f "$dst")"
  for p in $SEL; do
    jq -e --arg p "$p" '.[$p]' "$KIT/opcional-settings.json" >/dev/null 2>&1 || continue
    tmp="$(mktemp "$real.XXXXXX")"
    # shellcheck disable=SC2016 # filtro jq
    if jq --slurpfile k "$KIT/opcional-settings.json" --arg p "$p" '
        def scripts: [.. | .command? | strings | splits(" +") | gsub("[\"\u0027]"; "") | sub(".*/"; "") | select(test("\\.(py|sh)$") and . != "optional-hook.sh")];
        ($k[0][$p] // {}) as $f | ([$f.hooks // {} | scripts] | add // []) as $mios
        | def suyo: [.hooks[] | scripts] | any(. as $t | $mios | index($t) != null);
        .hooks = (reduce (($f.hooks // {}) | to_entries[]) as $e (.hooks // {};
            .[$e.key] = ($e.value + [(.[$e.key] // [])[] | select(suyo | not)])))
        | if .hooks == {} then del(.hooks) else . end
        | if $f.enabledPlugins then .enabledPlugins = ($f.enabledPlugins + (.enabledPlugins // {})) else . end
      ' "$real" > "$tmp" && jq empty "$tmp" 2>/dev/null; then
      if ! cmp -s "$tmp" "$real"; then
        if [ -n "${BK:-}" ] && [ ! -e "$BK/$name" ]; then mkdir -p "$(dirname "$BK/$name")"; cp -p "$real" "$BK/$name"; fi
        chmod --reference="$real" "$tmp"
        mv "$tmp" "$real"
      fi
      rm -f "$tmp"
    else
      rm -f "$tmp"
      echo "   AVISO: no se pudo cablear la pieza opcional $p en settings.json" >&2
    fi
  done
}

# Pieza sandbox: la clave `sandbox` de kit/sandbox/sandbox.json se anade solo si settings.json no tiene ya una.
# Una tuya, igual o distinta, no se toca (el sandbox es una frontera: cambiarla en silencio no es una opcion);
# avisos_sandbox dice cual de los casos es.
aplicar_sandbox_settings() {  # settings.json
  local dst="$1" tmp real name
  seleccionada sandbox || return 0
  [ -f "$dst" ] && jq empty "$dst" 2>/dev/null || return 0
  jq -e '.sandbox != null' "$dst" >/dev/null 2>&1 && return 0
  name="${dst#"${KIT_BASE:-$CLAUDE_HOME}"/}"; real="$dst"
  [ -L "$dst" ] && real="$(readlink -f "$dst")"
  tmp="$(mktemp "$real.XXXXXX")"
  if jq --slurpfile k "$KIT/sandbox/sandbox.json" '. + $k[0]' "$real" > "$tmp" && jq empty "$tmp" 2>/dev/null; then
    if [ -n "${BK:-}" ] && [ ! -e "$BK/$name" ]; then mkdir -p "$(dirname "$BK/$name")"; cp -p "$real" "$BK/$name"; fi
    chmod --reference="$real" "$tmp"
    mv "$tmp" "$real"
  else
    rm -f "$tmp"
    echo "   AVISO: no se pudo anadir la clave sandbox a settings.json" >&2
  fi
}
avisos_sandbox() {  # settings.json (el que queda: al aplicar, el fusionado; en el plan, el del arbol generado)
  local f="$1"
  seleccionada sandbox || return 0
  if [ ! -f "$f" ] || ! jq empty "$f" 2>/dev/null; then return 0; fi
  if jq -e --slurpfile k "$KIT/sandbox/sandbox.json" '.sandbox == $k[0].sandbox' "$f" >/dev/null; then
    echo "==> sandbox: clave estricta del kit en $f. AVISO: el sandbox corta git push por SSH y la red privada (VPN, hosts internos);"
    echo "    solo salen github.com, pypi.org y registry.npmjs.org. Hace falta bubblewrap y socat (el kit no los instala): doctor.sh dice lo que falta."
  else
    echo "==> AVISO: $f ya tenia una clave sandbox distinta de la del kit: se conserva la tuya, no se pisa."
    echo "    La del kit esta en $KIT/sandbox/sandbox.json para que la compares. doctor.sh dice lo que le falta a la que tienes."
  fi
}

# Tres claves tuyas dejan al kit sin efecto, y la fusion las respeta porque son tuyas: se avisa.
# disableAllHooks apaga todos los hooks, guards incluidos; defaultMode bypassPermissions pide el
# modo sin permisos, que el "disable" del kit deja inerte; env.CC_ALLOW_DESTRUCTIVE=1 apaga destructive-guard.sh. Se mira el fichero que queda: al
# aplicar, el ya fusionado; en el plan, el instalado.
avisos_settings() {  # settings.json
  local f="$1"
  if [ ! -f "$f" ] || ! jq empty "$f" 2>/dev/null; then return 0; fi
  if jq -e '.disableAllHooks == true' "$f" >/dev/null; then
    echo "==> AVISO: $f tiene disableAllHooks: true: no corre ningun hook, tampoco los guards del kit."
    echo "    Quita la clave para tener la proteccion del kit. doctor.sh lo marca como FAIL."
  fi
  # CC_ALLOW_DESTRUCTIVE=1 apaga destructive-guard.sh. La fusion respeta tu env, asi que un 1 previo sobrevive.
  if jq -e '(.env.CC_ALLOW_DESTRUCTIVE // "" | tostring) == "1"' "$f" >/dev/null; then
    echo "==> AVISO: $f tiene env.CC_ALLOW_DESTRUCTIVE=1: destructive-guard.sh queda apagado."
    echo "    Quita la clave para tener esa proteccion del kit. doctor.sh lo marca como WARN."
  fi
  if jq -e '.permissions.defaultMode == "bypassPermissions"' "$f" >/dev/null; then
    echo "==> AVISO: $f tiene permissions.defaultMode: bypassPermissions. Con disableBypassPermissionsMode"
    echo "    en \"disable\" (lo fija el kit al instalar) queda inerte: quitalo o elige otro modo."
  fi
}

# CLAUDE.md y AGENTS.md son instrucciones que escribes tu: no se pisan si ya las has tocado. Se
# deja la del kit al lado, como CLAUDE.kit.md o AGENTS.kit.md, y se avisa. Reemplazarla borraba
# trabajo irrecuperable por fusion automatica -- una prosa no se puede fusionar como un JSON.
# "Tocado" se decide con el sha256 de lo que escribio el kit la ultima vez ($DOCS_STATE, en $CLAUDE_HOME):
# si lo instalado coincide con el, no hay nada tuyo que perder y se actualiza (con backup). Sin ese
# registro (instalaciones de 1.7.x o anteriores) cualquier diferencia cuenta como tuya.
DOCS_STATE=".kit-docs.sha256"
CLAUDE_MD_PREVIO=0
DOCS_NO_ACTUALIZADOS=""
docs_sha_get() {  # base nombre -> sha registrado, o vacio
  { [ -f "$1/$DOCS_STATE" ] && awk -v n="$2" '$2 == n {print $1}' "$1/$DOCS_STATE"; } || true
}
docs_sha_set() {  # base nombre sha
  local t; t="$(mktemp "$1/$DOCS_STATE.XXXXXX")"
  { { [ -f "$1/$DOCS_STATE" ] && awk -v n="$2" '$2 != n' "$1/$DOCS_STATE"; } || true; printf '%s  %s\n' "$3" "$2"; } > "$t"
  mv -f "$t" "$1/$DOCS_STATE"
}
# Sin registro (1.7.x o antes): si lo instalado es una version versionada del kit en la historia git de este
# clon, tampoco es tuyo. Sin historia (ZIP, clon superficial) se queda la conducta de siempre.
docs_sha_historico() {  # nombre sha
  local c
  git -C "$KIT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
  for c in $(git -C "$KIT" rev-list HEAD -- "claude/$1" 2>/dev/null); do
    [ "$(git -C "$KIT" show "$c:./claude/$1" 2>/dev/null | sha256sum | cut -d' ' -f1)" = "$2" ] && return 0
  done
  return 1
}
install_claude_md() {  # src dst
  local src="$1" dst="$2" base n sha_src sha_dst
  base="$(dirname "$dst")"; n="$(basename "$dst" .md)"
  sha_src="$(sha256sum "$src" | cut -d' ' -f1)"
  if [ ! -f "$dst" ]; then
    cp -p "$src" "$dst"; docs_sha_set "$base" "$n.md" "$sha_src"; INSTALLED+=("$dst"); return
  fi
  if cmp -s "$src" "$dst"; then
    docs_sha_set "$base" "$n.md" "$sha_src"; rm -f "$base/$n.kit.md"; INSTALLED+=("$dst"); return
  fi
  sha_dst="$(sha256sum "$dst" | cut -d' ' -f1)"
  # Idem si lo instalado es el $n.kit.md que dejamos la vez anterior: la persona lo acepto copiandolo (cp), sin editarlo.
  if [ "$sha_dst" = "$(docs_sha_get "$base" "$n.md")" ] || { [ -f "$base/$n.kit.md" ] && cmp -s "$base/$n.kit.md" "$dst"; } \
     || { [ -z "$(docs_sha_get "$base" "$n.md")" ] && docs_sha_historico "$n.md" "$sha_dst"; }; then
    install_file "$src" "$dst"
    docs_sha_set "$base" "$n.md" "$sha_src"; rm -f "$base/$n.kit.md"
    echo "   $n.md actualizado a la version del kit (no lo habias modificado)."
    return
  fi
  # Un CLAUDE.md propio sin el import deja AGENTS.md instalado pero sin que nadie lo lea.
  if [ "$n" = "CLAUDE" ] && ! command grep -qE '^[[:space:]]*@[^[:space:]]*AGENTS\.md' "$dst"; then CLAUDE_MD_PREVIO=1; fi
  cp -p "$src" "$base/$n.kit.md"; INSTALLED+=("$base/$n.kit.md")
  DOCS_NO_ACTUALIZADOS="$DOCS_NO_ACTUALIZADOS $n"
  echo "   $n.md ya existe y difiere del kit: NO se toca."
  echo "   La version del kit queda en $n.kit.md para que compares y copies lo que quieras."
}

aviso_claude_md() {
  local n
  if [ -n "$DOCS_NO_ACTUALIZADOS" ]; then
    echo
    echo "==> AVISO:$(for n in $DOCS_NO_ACTUALIZADOS; do printf ' %s.md' "$n"; done) no se han actualizado: difieren del kit y no hay registro de que el kit las escribiera"
    echo "    ni coinciden con una version anterior del kit. Si NO las has editado y quieres la version nueva:"
    for n in $DOCS_NO_ACTUALIZADOS; do echo "      cp \"$CLAUDE_HOME/$n.kit.md\" \"$CLAUDE_HOME/$n.md\""; done
    echo "    A partir de ahi el kit las mantendra al dia mientras no las modifiques. Si las editaste, compara y copia a mano."
  fi
  [ "$CLAUDE_MD_PREVIO" -eq 1 ] || return 0
  echo
  echo "==> AVISO: ya tenias un CLAUDE.md y no se ha tocado. Añade @AGENTS.md a tu CLAUDE.md;"
  echo "    la plantilla del kit quedo en CLAUDE.kit.md. Sin eso, Claude no lee las instrucciones del kit."
}

install_kit_files() {  # base-dir: $CLAUDE_HOME al aplicar, o el arbol de plan
  local base="$1" f rel pz
  KIT_BASE="$base"
  mkdir -p "$base/hooks/lib" "$base/agents" "$base/templates" "$base/bin"
  install_claude_md "$KIT/claude/CLAUDE.md"       "$base/CLAUDE.md"
  install_claude_md "$KIT/claude/AGENTS.md"       "$base/AGENTS.md"
  install_settings  "$KIT/claude/settings.json"   "$base/settings.json"
  aplicar_opcional_settings "$base/settings.json"
  aplicar_sandbox_settings "$base/settings.json"
  install_file "$KIT/claude/sentinel-allowlist.json" "$base/sentinel-allowlist.json"
  install_file "$KIT/claude/.gitleaks.toml"       "$base/.gitleaks.toml"
  install_file "$KIT/claude/statusline-command.sh" "$base/statusline-command.sh"
  for f in "$KIT"/claude/agents/*; do [ -f "$f" ] && install_file "$f" "$base/agents/$(basename "$f")"; done
  while IFS= read -r -d '' f; do
    rel="${f#"$KIT"/claude/skills/}"
    if pz="$(opcional_de "skills/$rel")"; then seleccionada "$pz" || continue; fi
    mkdir -p "$base/skills/$(dirname "$rel")"
    install_file "$f" "$base/skills/$rel"
  done < <(find "$KIT/claude/skills" -type f -print0 2>/dev/null)
  for f in "$KIT"/claude/hooks/*;  do [ -f "$f" ] && install_file "$f" "$base/hooks/$(basename "$f")"; done
  for f in "$KIT"/claude/hooks/lib/*; do [ -f "$f" ] && install_file "$f" "$base/hooks/lib/$(basename "$f")"; done
  for f in "$KIT"/claude/bin/*;    do [ -f "$f" ] && install_file "$f" "$base/bin/$(basename "$f")"; done
  for f in "$KIT"/claude/templates/*; do [ -f "$f" ] && install_file "$f" "$base/templates/$(basename "$f")"; done
  if seleccionada sentinel; then mkdir -p "$base/sentinel"; fi
  for f in "$KIT"/sentinel/*;      do [ -f "$f" ] && install_file "$f" "$base/sentinel/$(basename "$f")"; done
  mkdir -p "$base/hooks/git"
  install_file "$KIT/claude/hooks/git/pre-commit" "$base/hooks/git/pre-commit"
  # El cockpit y los plugins del kit, copiados para que `scc` no dependa de donde este el clon. Sin tests ni
  # node_modules: pesan y no se ejecutan. Entran en el manifiesto como cualquier otro fichero.
  for f in mods/cockpit plugins/esenciales sandbox; do
    [ -d "$KIT/$f" ] || continue
    if pz="$(opcional_de "scc/$f/x")"; then seleccionada "$pz" || continue; fi
    while IFS= read -r -d '' src; do
      rel="${src#"$KIT"/}"
      mkdir -p "$base/scc/$(dirname "$rel")"
      install_file "$src" "$base/scc/$rel"
    done < <(find "$KIT/$f" \( -name tests -o -name node_modules \) -prune -o -type f -print0)
  done
  chmod +x "$base"/hooks/*.sh "$base"/hooks/git/pre-commit "$base"/statusline-command.sh "$base"/bin/* 2>/dev/null || true
}

# .kit-version y .kit-manifest: que version hay instalada y que escribio el kit (sha256 + ruta relativa; los
# enlaces del bindir, como ~bin/<cli>). uninstall.sh --kit borra solo lo que sigue con esa suma. Las entradas de
# una instalacion anterior que esta ya no escribe se conservan: son ficheros retirados que siguen siendo del kit.
write_kit_state() {
  local m="$CLAUDE_HOME/.kit-manifest" t f c ver=""
  t="$(mktemp "$m.XXXXXX")"
  {
    for f in "${INSTALLED[@]}"; do
      [ -f "$f" ] && printf '%s  %s\n' "$(sha256sum "$f" | cut -d' ' -f1)" "${f#"$CLAUDE_HOME"/}"
    done
    for c in $LINKED; do printf '%s  ~bin/%s\n' "$(printf '%s' "$CLAUDE_HOME/bin/$c" | sha256sum | cut -d' ' -f1)" "$c"; done
  } > "$t.new"
  if [ -f "$m" ]; then awk -F'  ' 'NR==FNR {seen[$2]=1; next} !($2 in seen)' "$t.new" "$m" > "$t.old"; else : > "$t.old"; fi
  cat "$t.new" "$t.old" | awk -F'  ' '{print $2 "\t" $0}' | LC_ALL=C sort | cut -f2- > "$t"
  rm -f "$t.new" "$t.old"; mv -f "$t" "$m"
  read -r ver < "$KIT/../VERSION" 2>/dev/null || true
  if [ -n "$ver" ]; then printf '%s\n' "$ver" > "$CLAUDE_HOME/.kit-version"; fi
}

# handoff y oraculo se llaman a pelo en las instrucciones y los hooks: sin estar en el PATH, «command not
# found». Se enlazan en ~/.local/bin SOLO si el hueco esta libre o ya es un enlace nuestro (a $CLAUDE_HOME/bin):
# un fichero o un enlace ajeno es de la persona y no se pisa.
# Y solo si CLAUDE_HOME es ~/.claude: una instalacion de prueba (tests, CI, CLAUDE_HOME=/ruta/alternativa)
# enlazaba en el ~/.local/bin real y, al borrar su ruta, dejaba enlaces colgantes que ya no se reparaban
# (contaban como ajenos). Con otro CLAUDE_HOME se imprimen las ordenes y no se escribe.
LOCAL_BIN="$HOME/.local/bin"
CLIS="handoff oraculo cupo efectividad scc"
clis_enlazables() { [ "$(realpath -m -- "$CLAUDE_HOME")" = "$(realpath -m -- "$HOME/.claude")" ]; }
cli_estado() {  # nombre -> libre | nuestro | ajeno
  local dst="$LOCAL_BIN/$1" t
  if [ -L "$dst" ]; then
    # Ruta canonica y no prefijo de texto: bin/../../x empezaba por "$CLAUDE_HOME/bin/" y contaba como nuestro.
    # realpath -m resuelve el enlace aunque este colgante. Nuestro = apunta exactamente a nuestro CLI, o es un
    # colgante hacia nuestro bin/ (un CLI retirado: se repara). Un fichero EXISTENTE distinto de nuestro bin/
    # (un wrapper de la persona) es ajeno y no se pisa.
    t="$(realpath -m -- "$dst")"
    if [ "$t" = "$(realpath -m -- "$CLAUDE_HOME/bin/$1")" ]; then echo nuestro
    elif [ ! -e "$t" ] && [ "$(dirname -- "$t")" = "$(realpath -m -- "$CLAUDE_HOME/bin")" ]; then echo nuestro
    else echo ajeno
    fi
  elif [ -e "$dst" ]; then echo ajeno
  else echo libre
  fi
}
enlazar_clis() {
  local c st
  LINK_AJENOS=""; LINKED=""
  if ! clis_enlazables; then
    echo "   CLAUDE_HOME ($CLAUDE_HOME) no es $HOME/.claude: no se toca $LOCAL_BIN. Si quieres los enlaces:"
    for c in $CLIS; do echo "     ln -s \"$CLAUDE_HOME/bin/$c\" \"$LOCAL_BIN/$c\""; done
    return 0
  fi
  for c in $CLIS; do
    st="$(cli_estado "$c")"
    # Sin forzar el enlace (ni -f): si entre la comprobacion y el ln aparece algo, ln falla y se trata como ajeno en vez de pisarlo.
    # Un enlace nuestro con otra grafia o colgante se retira (solo es un enlace) y se recrea con la ruta exacta.
    if [ "$st" = nuestro ] && [ "$(readlink "$LOCAL_BIN/$c")" != "$CLAUDE_HOME/bin/$c" ]; then
      rm -f -- "${LOCAL_BIN:?}/$c"; st=libre
    fi
    if [ "$st" = libre ]; then
      mkdir -p "$LOCAL_BIN"
      ln -s "$CLAUDE_HOME/bin/$c" "$LOCAL_BIN/$c" 2>/dev/null || st=ajeno
    fi
    if [ "$st" = ajeno ]; then
      LINK_AJENOS="$LINK_AJENOS $c"
      echo "   AVISO: $LOCAL_BIN/$c ya existe y no es un enlace a $CLAUDE_HOME/bin/$c: no se toca." >&2
    else
      LINKED="$LINKED $c"
      echo "   enlace: $LOCAL_BIN/$c -> $CLAUDE_HOME/bin/$c"
    fi
  done
}
aviso_path() {
  case ":$PATH:" in *":$LOCAL_BIN:"*) return 0 ;; esac
  # Con CLAUDE_HOME no estandar no se enlazo nada: decir que "no se encontraran" suena a que si estan enlazados.
  if ! clis_enlazables; then
    echo "==> AVISO: $LOCAL_BIN no esta en tu PATH. No se enlazo nada: si creas los enlaces de arriba, tendras que"
    echo "    añadir esa carpeta al PATH para usarlos por su nombre; sin enlaces, usa la ruta $CLAUDE_HOME/bin/<nombre>."
    return 0
  fi
  echo "==> AVISO: $LOCAL_BIN no esta en tu PATH, asi que handoff y oraculo no se encontraran."
  echo "    Abre una terminal nueva (Debian/Ubuntu lo añade al iniciar sesion si la carpeta ya existe)"
  echo "    o añade a tu ~/.bashrc:  export PATH=\"\$HOME/.local/bin:\$PATH\""
}

# Lo que --apply cambiaria en settings.json, clave a clave (el diff -u de abajo lo da en bruto): + anade, ~ cambia.
# Objetos: una linea por subclave nueva o distinta; listas (hooks, permisos): cuantas entradas se anaden.
mostrar_fusion_settings() {  # instalado nuevo
  local old="$1" new="$2" res
  [ -f "$new" ] && jq empty "$new" 2>/dev/null || return 0
  if [ -f "$old" ] && jq empty "$old" 2>/dev/null; then :; else old=/dev/null; fi
  res="$(jq -r --slurpfile o <(if [ "$old" = /dev/null ]; then echo '{}'; else cat "$old"; fi) '
    def r: tojson | if length > 70 then .[0:67] + "..." else . end;
    ($o[0] // {}) as $old
    | to_entries[] | .key as $k | .value as $v
    | if ($old | has($k) | not) then
        (if ($v | type) == "object" then "    + \($k): " + ($v | keys | join(", ")) else "    + \($k) = \($v | r)" end)
      elif $old[$k] == $v then empty
      elif ($v | type) == "object" and ($old[$k] | type) == "object" then
        ($v | to_entries[] | . as $e | $e.key as $s | select($old[$k][$s] != $e.value)
          | "    \(if $old[$k] | has($s) then "~" else "+" end) \($k).\($s)"
            + (if ($e.value | type) == "array" then " (\((($e.value) - ($old[$k][$s] // [])) | length) entradas nuevas)" else " = \($e.value | r)" end))
      else "    ~ \($k) = \($v | r)" end' "$new")"
  echo "==> settings.json: claves que --apply anadiria (+) o cambiaria (~):"
  if [ -n "$res" ]; then echo "$res"; else echo "    (ninguna)"; fi
}

run_diff_first() {
  local out_temporal=0 out marker=".scc-out-marker" salida="${SCC_OUT:-${MCHARNESS_OUT:-}}" real_out real_home solape=0 f BK
  if [ -n "$salida" ]; then
    out="$salida"
    real_out="$(realpath -m -- "$out")"; real_home="$(realpath -m -- "$CLAUDE_HOME")"
    # Solape = iguales o una contiene a la otra: generar el plan ahi pisaria la instalacion.
    case "$real_out/" in "$real_home"/*) solape=1 ;; esac
    case "$real_home/" in "$real_out"/*) solape=1 ;; esac
    if [ "$solape" -eq 1 ]; then
      echo "==> SCC_OUT ($out) solapa con CLAUDE_HOME ($CLAUDE_HOME): no se genera el plan ahi." >&2
      exit 1
    fi
    if [ -e "$out" ] || [ -L "$out" ]; then
      if { [ -f "$out/$marker" ] || [ -f "$out/.mcharness-out-marker" ]; } && [ ! -L "$out" ]; then
        # Solo un arbol que escribio este mismo script (lleva su marcador).
        rm -rf -- "$out"
      elif [ -d "$out" ] && [ ! -L "$out" ] && [ -z "$(ls -A -- "$out")" ]; then
        :
      else
        echo "==> SCC_OUT ($out) existe y no es un plan anterior de este instalador (sin marcador): no se borra." >&2
        exit 1
      fi
    fi
  else
    # Directorio nuevo y exclusivo por ejecucion: no hay nada previo que borrar, y se borra al salir. Para
    # quedarse con el arbol (y copiar a mano de ahi) se da SCC_OUT=<directorio>, que no se borra.
    out="$(mktemp -d "${TMPDIR:-/tmp}/scc-plan.XXXXXX")"
    # shellcheck disable=SC2064 # $out se expande ahora, a proposito: es el temporal de esta ejecucion
    trap "rm -rf -- '$out'" EXIT
    out_temporal=1
  fi
  mkdir -p "$out"; : > "$out/$marker"
  # El plan ensena lo que haria --apply: lo que se fusiona o no se pisa parte del instalado. Sobre un
  # arbol vacio daba por borrados tu env, tus permisos, tus hooks y tu CLAUDE.md. Copia y no enlace:
  # install_settings escribe a traves de un enlace. Sus backups y sus mensajes no son del plan; los
  # backups, dentro de su arbol, para que un fallo a mitad no deje nada fuera.
  for f in settings.json CLAUDE.md AGENTS.md "$DOCS_STATE"; do
    if [ -f "$CLAUDE_HOME/$f" ]; then cp -L -- "$CLAUDE_HOME/$f" "$out/$f"; fi
  done
  BK="$out/.scc-plan-bk"
  install_kit_files "$out" >/dev/null
  rm -rf -- "$BK"; rm -f -- "$out/$DOCS_STATE"

  if is_git_repo_with_remote; then
    echo "==> $CLAUDE_HOME es un repositorio git con remoto configurado: no se escribe nada ahi."
  else
    echo "==> Modo --plan: no se escribe nada en $CLAUDE_HOME."
  fi
  if [ "$out_temporal" -eq 1 ]; then
    echo "    Arbol que se instalaria: temporal, se borra al terminar (con SCC_OUT=<directorio> se conserva en ese)."
  else
    echo "    Arbol que se instalaria, generado en: $out"
  fi
  echo

  local rel
  local new=() changed=() same=()
  while IFS= read -r -d '' f; do
    rel="${f#"$out"/}"
    if [ ! -e "$CLAUDE_HOME/$rel" ]; then
      new+=("$rel")
    elif cmp -s "$f" "$CLAUDE_HOME/$rel"; then
      same+=("$rel")
    else
      changed+=("$rel")
    fi
  done < <(find "$out" -type f ! -name "$marker" -print0)

  echo "==> nuevos (no existen en $CLAUDE_HOME):"
  if [ "${#new[@]}" -gt 0 ]; then printf '    %s\n' "${new[@]}"; else echo "    (ninguno)"; fi
  echo "==> identicos (nada que hacer):"
  if [ "${#same[@]}" -gt 0 ]; then printf '    %s\n' "${same[@]}"; else echo "    (ninguno)"; fi
  echo "==> modificados (diff completo abajo):"
  if [ "${#changed[@]}" -eq 0 ]; then echo "    (ninguno)"; fi

  for rel in "${changed[@]}"; do
    echo "----- diff: $rel -----"
    diff -u "$CLAUDE_HOME/$rel" "$out/$rel" || true
  done
  mostrar_fusion_settings "$CLAUDE_HOME/settings.json" "$out/settings.json"
  if seleccionada cockpit; then
    echo "==> cockpit del kit: se copiaria a $CLAUDE_HOME/scc (lanzador: scc)."
  fi
  aviso_opcionales
  aviso_conservadas
  aviso_claude_md
  aviso_desactivados
  avisos_settings "$CLAUDE_HOME/settings.json"
  avisos_sandbox "$out/settings.json"

  if is_git_repo_with_remote; then
    echo
    echo "==> $CLAUDE_HOME es tu propio repo git (con remoto): no se sobreescribe sin"
    echo "    que lo veas. Que hacer:"
  else
    echo
    echo "==> --plan solo muestra lo que se instalaria; $CLAUDE_HOME no se ha tocado. Que hacer:"
  fi
  echo
  if clis_enlazables; then
    echo "==> En modo aplicar (--apply) tambien se enlazarian handoff y oraculo en $LOCAL_BIN (solo si el hueco"
    echo "    esta libre o ya es un enlace a $CLAUDE_HOME/bin). Estado ahora:"
    for c in $CLIS; do echo "      $c: $(cli_estado "$c")"; done
  else
    echo "==> En modo aplicar (--apply) no se tocaria $LOCAL_BIN: CLAUDE_HOME no es $HOME/.claude."
    echo "    Se imprimirian las ordenes ln -s para que enlaces tu, si quieres."
  fi
  echo "      1. Revisa arriba los ficheros nuevos/modificados y las claves de settings.json que se tocarian."
  if [ "$out_temporal" -eq 1 ]; then
    echo "      2. Si quieres copiar a mano lo que adoptes, repite con SCC_OUT=<directorio> para conservar el arbol."
  else
    echo "      2. Copia a mano lo que quieras adoptar de $out a $CLAUDE_HOME."
  fi
  if git -C "$CLAUDE_HOME" rev-parse --git-dir >/dev/null 2>&1; then
    echo "      3. Commitea esos cambios en TU repo (el privado), como de costumbre."
  fi
  cat <<EOF

    Si en vez de eso quieres que este instalador escriba directamente sobre
    $CLAUDE_HOME (con el backup habitual de siempre), vuelve a lanzarlo con:
        bash $KIT/install.sh --apply
EOF
}

if [ "$MODE_APPLY" -eq 0 ] && { [ "$MODE_PLAN" -eq 1 ] || is_git_repo_with_remote; }; then
  run_diff_first
  exit 0
fi

STAMP="$(date -u +%Y%m%dT%H%M%SZ 2>/dev/null || echo backup)-$$-${RANDOM:-0}"
BK="$CLAUDE_HOME/backups/$STAMP"

echo "==> Instalando en $CLAUDE_HOME"
clis_enlazables || echo "AVISO: los hooks cablean \$HOME/.claude/...: con $CLAUDE_HOME en su lugar no se ejecutan. Usa HOME=<dir> para una instalacion de prueba."
# Estado previo de settings.json, para que uninstall.sh --kit lo devuelva byte a byte: solo en la primera
# instalacion (sin manifiesto ni registro de docs; tras una del kit el fichero ya lleva claves suyas).
if [ -f "$CLAUDE_HOME/settings.json" ] && [ ! -e "$CLAUDE_HOME/.kit-manifest" ] && [ ! -e "$CLAUDE_HOME/$DOCS_STATE" ] \
   && [ ! -e "$CLAUDE_HOME/.kit-settings-pre.json" ] && jq empty "$CLAUDE_HOME/settings.json" 2>/dev/null; then
  cp -L "$CLAUDE_HOME/settings.json" "$CLAUDE_HOME/.kit-settings-pre.json"
fi
install_kit_files "$CLAUDE_HOME"

# Hooks que el kit ya no trae (settings.json ya no los cablea): se borra el script solo si su suma es la de una
# version publicada; uno modificado por la persona se conserva y se dice.
for name in $RETIRADOS; do
  f="$CLAUDE_HOME/hooks/$name"
  [ -f "$f" ] || continue
  if retirado_publicado "$f" "$name"; then
    mkdir -p "$BK/hooks"; mv -- "$f" "$BK/hooks/$name"; echo "==> hook retirado del kit, movido a $BK/hooks/$name"
  else
    echo "==> hook retirado del kit y modificado por ti, se conserva: hooks/$name (ya no esta cableado; borralo si no lo usas)"
  fi
done
# Agentes y skills retirados en la 2.0 (strategist, domain-modeling, grilling, to-questionnaire, writing-for-agents): la
# misma regla. Una 1.9.1 no dejo manifiesto, asi que lo unico que prueba que son del kit es su suma publicada.
while IFS= read -r rel; do
  f="$CLAUDE_HOME/$rel"
  { [ -f "$f" ] && [ ! -L "$f" ] && ruta_propia "$rel"; } || continue
  if retirado_publicado "$f" "$rel"; then
    mkdir -p "$BK/$(dirname "$rel")"; mv -- "$f" "$BK/$rel"; echo "==> retirado del kit, movido a $BK/$rel"
    d="$(dirname "$rel")"
    while [ "$d" != . ] && rmdir -- "$CLAUDE_HOME/$d" 2>/dev/null; do d="$(dirname "$d")"; done
  else
    echo "==> retirado del kit y modificado por ti, se conserva: $rel (borralo si no lo usas)"
  fi
done < <(retirados_rutas)

# --- gitleaks: dependencia de la Capa 2 (opcional; la Capa 1 no la necesita) -
gitleaks_present() {
  if command -v gitleaks >/dev/null 2>&1; then return 0; fi
  if [ -x "$HOME/.local/bin/gitleaks" ]; then return 0; fi
  return 1
}

maybe_install_gitleaks() {
  if gitleaks_present; then
    echo "==> gitleaks ya presente."
    rm -f "$CLAUDE_HOME/.gitleaks-checksum-mismatch" 2>/dev/null || true
    return 0
  fi

  local want="${GITLEAKS_AUTO_INSTALL:-}"
  if [ -z "$want" ]; then
    if [ -t 0 ] && [ -t 1 ]; then
      read -r -p "==> gitleaks no encontrado. ¿Instalarlo en \$HOME/.local/bin (con verificacion de checksum)? [y/N] " want
    else
      want="n"
    fi
  fi
  case "$want" in
    1|y|Y|yes|YES) : ;;
    *)
      echo "==> gitleaks no instalado: la Capa 2 de secretos (pre-commit) no podra activarse."
      echo "    La Capa 1 (secret-guard.sh) sigue activa sin el. Instalalo a mano"
      echo "    (kit/docs/02-install.md) o vuelve a correr con GITLEAKS_AUTO_INSTALL=1."
      return 0
      ;;
  esac

  local arch tmp_dir url tarball expected_sha256
  case "$(uname -m)" in
    x86_64) arch="x64"; expected_sha256="$GITLEAKS_SHA256_LINUX_X64" ;;
    aarch64|arm64) arch="arm64"; expected_sha256="$GITLEAKS_SHA256_LINUX_ARM64" ;;
    *)
      echo "==> Arquitectura $(uname -m) no soportada por la instalacion automatica de gitleaks. Instalalo a mano."
      return 0
      ;;
  esac

  tmp_dir="$(mktemp -d)"
  tarball="gitleaks_${GITLEAKS_VERSION}_linux_${arch}.tar.gz"
  url="https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/${tarball}"

  echo "==> Descargando gitleaks $GITLEAKS_VERSION ($arch)..."
  if ! curl -fsSL --max-time 30 -o "$tmp_dir/$tarball" "$url"; then
    echo "==> No se pudo descargar gitleaks (sin red o release inaccesible). La Capa 2 sigue sin activarse."
    rm -rf "$tmp_dir"; return 0
  fi

  # Verificacion de integridad contra el hash FIJADO en este script (arriba),
  # no contra el checksums.txt que publica la propia release: ese fichero lo
  # sirve el mismo host que el tarball, asi que no protege contra una release
  # comprometida, solo contra corrupcion en transito -- y el hash fijado ya
  # cubre eso. Se decide no consultar tambien el checksums.txt de red como
  # comprobacion secundaria: no anadiria ninguna garantia que el pin no de ya
  # (si el pin se queda obsoleto en un bump de GITLEAKS_VERSION, esta misma
  # comparacion falla igual, de forma segura, en vez de necesitar una segunda
  # fuente de red para notarlo) y si anadiria una llamada de red y una
  # superficie de fallo mas.
  if ! ( cd "$tmp_dir" && echo "$expected_sha256  $tarball" | sha256sum -c - >/dev/null 2>&1 ); then
    echo "==> ALERTA: el checksum de gitleaks no coincide con el fijado en kit/install.sh." >&2
    echo "    Puede ser una release comprometida, un binario servido distinto del esperado," >&2
    echo "    o que GITLEAKS_VERSION se subio sin actualizar el hash (ver CONTRIBUTING.md)." >&2
    echo "    Abortando instalacion de gitleaks; la Capa 2 sigue sin activarse." >&2
    mkdir -p "$CLAUDE_HOME"
    {
      echo "timestamp=$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo desconocido)"
      echo "version=$GITLEAKS_VERSION"
      echo "arch=$arch"
      echo "expected_sha256=$expected_sha256"
    } >> "$CLAUDE_HOME/.gitleaks-checksum-mismatch"
    rm -rf "$tmp_dir"
    return 2
  fi

  if ! tar -xzf "$tmp_dir/$tarball" -C "$tmp_dir" gitleaks 2>/dev/null; then
    echo "==> No se pudo extraer el binario de gitleaks. La Capa 2 sigue sin activarse."
    rm -rf "$tmp_dir"; return 0
  fi

  mkdir -p "$HOME/.local/bin"
  if install -m 0755 "$tmp_dir/gitleaks" "$HOME/.local/bin/gitleaks" 2>/dev/null; then
    echo "==> gitleaks $GITLEAKS_VERSION instalado y verificado (checksum SHA-256 fijado en el repo) en \$HOME/.local/bin/gitleaks."
    rm -f "$CLAUDE_HOME/.gitleaks-checksum-mismatch" 2>/dev/null || true
  else
    echo "==> Sin permisos para instalar en \$HOME/.local/bin. La Capa 2 sigue sin activarse."
  fi
  rm -rf "$tmp_dir"
  return 0
}

gl_rc=0
maybe_install_gitleaks || gl_rc=$?
if [ "$gl_rc" -eq 2 ]; then
  echo "==> Revisa \$CLAUDE_HOME/.gitleaks-checksum-mismatch y kit/docs/05-security.md antes de reintentar. doctor.sh tambien lo reporta."
fi

echo "==> Config instalada. Terceros (ver docs/): agent-browser, venv de tools. Plugins: install-plugins.sh."
echo "==> CLIs handoff y oraculo (valen en Claude Code, Codex y opencode):"
enlazar_clis
write_kit_state
echo "==> El kit no usa claves: no hay nada que rellenar; los servicios externos son opcionales."
echo "==> Capa 2 de secretos (gitleaks pre-commit) es opt-in, por repositorio. Actívala DONDE QUIERAS con:"
echo "       bash $KIT/install.sh --enable-secrets-layer2   # ejecútalo dentro del repo a proteger"
echo "    o el one-liner manual:  git config core.hooksPath \"$CLAUDE_HOME/hooks/git\""
echo "==> Verifica:            bash $KIT/doctor.sh"
echo "==> Reinicia las sesiones abiertas de Claude Code: no recargan el cockpit ni los hooks del kit."
aviso_opcionales
aviso_conservadas
aviso_claude_md
aviso_desactivados
avisos_settings "$CLAUDE_HOME/settings.json"
avisos_sandbox "$CLAUDE_HOME/settings.json"
aviso_path
if [ -n "${LINK_AJENOS:-}" ]; then
  echo "==> AVISO: no se enlazo$LINK_AJENOS (ya existia en $LOCAL_BIN). Usa la ruta $CLAUDE_HOME/bin/<nombre> o resuelve el conflicto."
fi
# Veredicto de una linea: doctor sobre lo recien instalado. El instalador sale 1 solo si doctor da algun FAIL; un WARN no cambia el rc.
doc_out="$(CLAUDE_HOME="$CLAUDE_HOME" bash "$KIT/doctor.sh" 2>&1)" && doc_rc=0 || doc_rc=$?
doc_fail="$(grep -c '^FAIL' <<<"$doc_out" || true)"; doc_warn="$(grep -c '^WARN' <<<"$doc_out" || true)"
# Un doctor que muere sin imprimir FAIL no es un OK.
if [ "$doc_rc" -ne 0 ] && [ "$doc_fail" -eq 0 ]; then echo "==> doctor: no termino (rc=$doc_rc). Detalle: bash $KIT/doctor.sh"; exit 1; fi
if [ "$doc_fail" -eq 0 ]; then doc_veredicto="OK"; else doc_veredicto="$doc_fail FAIL"; fi
[ "$doc_fail" -eq 0 ] || grep '^FAIL' <<<"$doc_out"
echo "==> doctor: $doc_veredicto, $doc_warn WARN. Detalle: bash $KIT/doctor.sh"
if [ "$doc_fail" -gt 0 ]; then
  # No cambian el rc dos FAIL que este instalador ya anuncio arriba y con los que sigue a proposito:
  # python3 ausente cuando se pidio --sin-python, y el checksum de gitleaks (dependencia opcional, con su ALERTA).
  doc_asumidos_re='checksum de gitleaks no coincidio'
  [ "$SIN_PYTHON" -eq 1 ] && doc_asumidos_re="$doc_asumidos_re|python3 no instalado"
  doc_asumidos="$(grep '^FAIL' <<<"$doc_out" | grep -cE "$doc_asumidos_re" || true)"
  [ "$doc_fail" -le "$doc_asumidos" ] || exit 1
fi
