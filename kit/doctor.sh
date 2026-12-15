#!/usr/bin/env bash
# doctor.sh — Verifica una instalación del kit. Evidencia por componente.
# Uso: [CLAUDE_HOME=$HOME/.claude] bash doctor.sh
set -uo pipefail
KIT="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=SCRIPTDIR/opcional.sh
. "$KIT/opcional.sh"
CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
if ! command -v jq >/dev/null 2>&1; then
  echo "FAIL · jq no instalado (requerido por doctor; ver docs/02-install.md)"
  exit 1
fi
fails=0
pass(){ echo "PASS · $1"; }
warn(){ echo "WARN · $1"; }
fail(){ echo "FAIL · $1"; fails=$((fails+1)); }

echo "== doctor: CLAUDE_HOME=$CLAUDE_HOME =="

# 0. Los hooks de settings.json cablean $HOME/.claude/...: con otro directorio efectivo no se ejecutan.
# shellcheck disable=SC2016 # texto literal, no interpolacion de shell
[ "$(realpath -m -- "$CLAUDE_HOME")" = "$(realpath -m -- "$HOME/.claude")" ] || warn 'los hooks cablean $HOME/.claude: con otro directorio ('"$CLAUDE_HOME"') no se ejecutan'

# 1. settings.json válido
if [ -f "$CLAUDE_HOME/settings.json" ] && jq empty "$CLAUDE_HOME/settings.json" 2>/dev/null; then
  pass "settings.json válido  (fuente: jq empty)"
else
  fail "settings.json ausente o inválido"
fi
# 1a. CLAUDE_CONFIG_DIR definida pero vacia NO equivale a no definirla: claude la toma como directorio "" y
# `claude auth status` da loggedIn:false (medido). Con `unset CLAUDE_CONFIG_DIR` vuelve el directorio por defecto.
if [ "${CLAUDE_CONFIG_DIR+set}" = set ] && [ -z "$CLAUDE_CONFIG_DIR" ]; then
  warn "CLAUDE_CONFIG_DIR esta definida pero vacia: claude no la ignora y la sesion sale como no iniciada. Usa unset CLAUDE_CONFIG_DIR (o dale un directorio)"
fi
# 1b. disableAllHooks: true apaga todos los hooks, guards incluidos, aunque cada fichero este en su
# sitio: el resto de checks saldria en verde sobre un kit que no protege nada. install.sh lo respeta y avisa.
if jq -e '.disableAllHooks == true' "$CLAUDE_HOME/settings.json" >/dev/null 2>&1; then
  fail "settings.json tiene disableAllHooks: true: no corre ningun hook, tampoco los guards. Quita la clave"
fi

# 1c. env.CC_ALLOW_DESTRUCTIVE=1 apaga destructive-guard.sh (su linea 10). La fusion de install.sh respeta tu env,
# asi que un 1 previo sobrevive a reinstalar. Es WARN: puede ser deliberado, pero no debe pasar inadvertido.
if jq -e '(.env.CC_ALLOW_DESTRUCTIVE // "" | tostring) == "1"' "$CLAUDE_HOME/settings.json" >/dev/null 2>&1; then
  warn "settings.json tiene env.CC_ALLOW_DESTRUCTIVE=1: destructive-guard.sh esta apagado. Quita la clave para recuperar esa proteccion"
fi

# 1d. Version de claude. CLAUDE_PROBADA es la version minima con la que se probo el kit. WARN y no FAIL: con
# otra puede funcionar, pero no esta probado. Comparacion por version (sort -V).
# Una sola fuente: MIN_CLAUDE_CODE del cockpit (lo que el codigo exige; scc la lee igual). test_doc_claims y
# test_docs_enlaces comprueban que ningun documento diga otra.
CLAUDE_PROBADA="$(grep -Eo "MIN_CLAUDE_CODE = '[0-9.]+'" "$KIT/mods/cockpit/hooks/register.tsx" 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
if [ -z "$CLAUDE_PROBADA" ]; then
  warn "no se pudo leer la version minima de Claude Code de kit/mods/cockpit/hooks/register.tsx: no se compara la de claude"
  claude_v=""
elif ! command -v claude >/dev/null 2>&1 && [ -x "$HOME/.local/bin/claude" ]; then
  warn "claude esta instalado en $HOME/.local/bin/claude pero ese directorio no esta en tu PATH: añade export PATH=\"\$HOME/.local/bin:\$PATH\" a tu ~/.bashrc y abre una terminal nueva; no se ha comprobado su version"
  claude_v=""
elif ! command -v claude >/dev/null 2>&1; then
  warn "claude no se encuentra en el PATH: instala Claude Code (el kit se probo con $CLAUDE_PROBADA) y comprueba con claude --version"
else
  claude_v="$(timeout 10 claude --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
  if [ -z "$claude_v" ]; then
    warn "no se pudo leer la version de claude (claude --version); el kit se probo con $CLAUDE_PROBADA"
  elif [ "$(printf '%s\n%s\n' "$CLAUDE_PROBADA" "$claude_v" | sort -V | head -1)" = "$CLAUDE_PROBADA" ]; then
    pass "claude $claude_v (kit probado con $CLAUDE_PROBADA)  (fuente: claude --version)"
  else
    warn "claude $claude_v es anterior a $CLAUDE_PROBADA, la version con la que se probo el kit: actualizalo (claude update)"
  fi
  # onFailure:"block" (guards de Bash en settings.json) lo honra claude >= 2.1.295: antes, un guard que no
  # arranca o agota su timeout deja pasar el comando.
  if [ -n "$claude_v" ] && jq -e '[.. | .onFailure? // empty] | index("block")' "$CLAUDE_HOME/settings.json" >/dev/null 2>&1 \
     && [ "$(printf '%s\n%s\n' "2.1.295" "$claude_v" | sort -V | head -1)" != "2.1.295" ]; then
    warn "claude $claude_v es anterior a 2.1.295: no honra onFailure:\"block\", asi que un guard que falla o agota su timeout deja pasar el comando. Actualizalo (claude update)"
  fi
fi

# 1e. Version del kit instalada (.kit-version, la escribe install.sh --apply) frente a la del clon desde el que se
# lanza el doctor. WARN, con la orden: una instalacion vieja sigue funcionando, pero no lleva lo nuevo.
kit_clon=""; read -r kit_clon < "$KIT/../VERSION" 2>/dev/null || true
kit_inst=""; read -r kit_inst < "$CLAUDE_HOME/.kit-version" 2>/dev/null || true
if [ -z "$kit_inst" ]; then
  warn "sin .kit-version: instalacion anterior a la 2.0 o no hecha con install.sh. Reinstala para registrar la version: bash $KIT/install.sh --apply"
elif [ -n "$kit_clon" ] && [ "$kit_inst" != "$kit_clon" ]; then
  warn "version del kit instalada $kit_inst, distinta de la de este clon $kit_clon: actualiza con bash $KIT/install.sh --apply"
else
  pass "version instalada del kit: $kit_inst  (fuente: .kit-version)"
fi

# 2. hooks referenciados existen y son ejecutables
if [ -f "$CLAUDE_HOME/settings.json" ]; then
  # shellcheck disable=SC2016 # patron literal para grep -oE, no interpolacion de shell
  refs="$(jq -r '.hooks // {} | .. | .command? // empty' "$CLAUDE_HOME/settings.json" 2>/dev/null \
          | grep -oE '\$HOME/\.claude/hooks/[^" ]+|\$HOME/\.claude/sentinel/[^" ]+' | sort -u)"
  miss=0
  while IFS= read -r r; do
    [ -z "$r" ] && continue
    path="${r/\$HOME/$HOME}"; path="${path/$HOME\/.claude/$CLAUDE_HOME}"
    if [ ! -e "$path" ]; then
      fail "hook/ref no encontrado: $r"; miss=1
    elif [[ "$path" == *.sh && ! -x "$path" ]]; then
      fail "hook no ejecutable: $r"; miss=1
    fi
  done <<< "$refs"
  [ "$miss" -eq 0 ] && pass "hooks referenciados presentes y ejecutables  (fuente: jq .hooks + test -e/-x)"
  # Un hook que el kit retiro y settings.json aun cablea: la lista de nombres es la de hooks-retirados.sha256 (la misma que usa install.sh).
  while IFS= read -r r; do
    [ -z "$r" ] && continue
    awk -F'  ' -v n="${r##*/}" '$0 !~ /^#/ && $2 == n {f=1} END {exit !f}' "$KIT/hooks-retirados.sha256" \
      && warn "hook retirado aun cableado en settings.json: ${r##*/}. Quita esa entrada de hooks (el kit ya no lo trae)"
  done <<< "$refs"
  # Lo anterior solo mira lo que settings.json YA cita: con {} no hay nada que fallar y salia verde sin un solo guard.
  # Se compara al reves: todo script que cablea la plantilla del kit debe estar cableado en el settings.json vivo.
  # shellcheck disable=SC2016 # filtro jq: el $k es de jq
  # Un comando puede citar el CLAUDE_HOME absoluto (fuera de ~/.claude): se lee como .claude/ antes de buscar.
  faltan="$(jq -r --slurpfile k "$KIT/claude/settings.json" --arg ch "$CLAUDE_HOME" '
      def scripts: [.hooks // {} | .. | .command? | strings | split($ch + "/") | join(".claude/")
                    | scan("\\.claude/(?:hooks|sentinel)/[^ \"\u0027]+") | sub(".*/"; "")] | unique;
      ($k[0] | scripts) - scripts | join(" ")' "$CLAUDE_HOME/settings.json" 2>/dev/null)"
  # Un hook que la persona quito a proposito consta, una linea por script, en $CLAUDE_HOME/.kit-desactivados
  # (kit/docs/OPERAR.md): eso es INFO, no FAIL. FAIL queda para lo que falta sin constar ahi.
  desactivados="$CLAUDE_HOME/.kit-desactivados"; rotos=""; apagados=""
  # Un nombre se compara sin el prefijo hooks/ o sentinel/ (`hooks/x.sh` y `x.sh` son lo mismo), como en install.sh.
  desact_consta() {
    local n="${1#hooks/}" l; n="${n#sentinel/}"
    [ -f "$desactivados" ] || return 1
    while IFS= read -r l || [ -n "$l" ]; do
      case "$l" in ''|'#'*) continue ;; esac
      l="${l#hooks/}"; l="${l#sentinel/}"
      [ "$l" = "$n" ] && return 0
    done < "$desactivados"
    return 1
  }
  # Guards de seguridad = los scripts de los PreToolUse de la plantilla y de las piezas opcionales (Sentinel): apagarlos
  # deja de proteger, no es un simple INFO.
  # shellcheck disable=SC2016 # filtro jq
  guards="$(jq -r --slurpfile o "$KIT/opcional-settings.json" '[((.hooks.PreToolUse // []) + ([$o[0][] | .hooks.PreToolUse? // []] | add // []))[].hooks[].command | strings | scan("\\.claude/(?:hooks|sentinel)/[^ \"\u0027]+") | sub(".*/"; "")] | unique | join(" ")' "$KIT/claude/settings.json" 2>/dev/null)"
  guard_apagado() { # nombre -> avisa y sale 0 si es un guard de seguridad
    case " $guards " in *" ${1##*/} "*) warn "guard de seguridad desactivado por ti: ${1##*/} (consta en .kit-desactivados). Mientras siga apagado deja de proteger lo que ese guard bloquea; si no lo apagaste tu, restaura su entrada en settings.json y borra la linea de $desactivados"; return 0 ;; esac
    return 1
  }
  for s in $faltan; do
    if desact_consta "$s"; then guard_apagado "$s" || apagados="$apagados $s"; else rotos="$rotos $s"; fi
  done
  if [ -n "$rotos" ]; then
    fail "settings.json no cablea hook(s) del kit:${rotos}. Sin ellos no hay guard. Reinstala (install.sh), restaura tu settings.json o, si los quitaste tu, anota el script en $desactivados (kit/docs/OPERAR.md)"
  else
    pass "settings.json cablea todos los hooks del kit salvo los que desactivaste  (fuente: jq .hooks contra kit/claude/settings.json)"
  fi
  [ -n "$apagados" ] && echo "INFO · desactivado por ti (consta en .kit-desactivados):$apagados"
  # Lo contrario: consta como apagado y esta cableado (lo suele devolver install.sh --apply al actualizar).
  if [ -f "$desactivados" ]; then
    while IFS= read -r s; do
      case "$s" in ''|'#'*) continue ;; esac
      s="${s#hooks/}"; s="${s#sentinel/}"
      case "$s" in */*) continue ;; esac
      case " $faltan " in *" $s "*) continue ;; esac
      warn ".kit-desactivados lista $s pero settings.json lo cablea: quitalo de settings.json otra vez o borra la linea de $desactivados"
    done < "$desactivados"
  fi
  # install.sh conserva los hooks que no son del kit (fusion por propietario). Se listan para que uno
  # tuyo muerto o duplicado se vea: el 21-oct la reinstalacion se llevo un sensor y nada lo dijo.
  ajenos="$(jq -r --slurpfile k "$KIT/claude/settings.json" --slurpfile o "$KIT/opcional-settings.json" '
      [($k[0].hooks // {}), ($o[0][] | .hooks? // {}) | .. | .command? // empty] as $kit
      | [.hooks // {} | to_entries[] | .key as $e | .value[]?.hooks[]? | (.command // "type \(.type)") as $c
         | select($c | IN($kit[]) | not) | "\($e) \($c)"]
      | select(length > 0) | "\(length) (\(join("; ")))"' "$CLAUDE_HOME/settings.json" 2>/dev/null)"
  [ -n "$ajenos" ] && pass "hooks ajenos al kit, conservados al instalar: $ajenos  (fuente: jq .hooks contra kit/claude/settings.json)"
fi

# 2a. Agentes y skills que el kit retiro (rutas con barra en hooks-retirados.sha256) y siguen instalados:
# siguen cargando como agente o skill aunque el kit ya no los traiga ni los actualice.
while IFS= read -r rel; do
  p="$CLAUDE_HOME/$rel"
  { [ -f "$p" ] && [ ! -L "$p" ]; } || continue
  # Bajo una carpeta enlazada (skill proyectada desde otro repo) no es del kit: install.sh tampoco la toca.
  [ "$(cd "$(dirname "$p")" && pwd -P)" = "$(cd "$CLAUDE_HOME" && pwd -P)/$(dirname "$rel")" ] || continue
  if command grep -qxF "$(sha256sum < "$p" | cut -d' ' -f1)  $rel" "$KIT/hooks-retirados.sha256"; then
    warn "$rel lo retiro el kit y sigue instalado (version publicada): bash $KIT/install.sh --apply lo borra"
  else
    warn "$rel lo retiro el kit y lo modificaste: ya no se actualiza; borralo si no lo usas"
  fi
done < <(awk -F'  ' '$0 !~ /^#/ && $2 ~ /\// {print $2}' "$KIT/hooks-retirados.sha256" 2>/dev/null | LC_ALL=C sort -u)

# 2b0. CLIs del flujo de estado y plantilla. Sin bin/handoff, bin/oraculo o templates/nucleo.md el flujo v3
# no arranca: es FAIL. Que no esten en el PATH es WARN (se resuelve con una terminal nueva o el enlace).
for cli in handoff oraculo; do
  if [ -x "$CLAUDE_HOME/bin/$cli" ]; then
    pass "bin/$cli presente y ejecutable  (fuente: test -x)"
  fi
  # Resolverse no basta: un $cli ajeno primero en el PATH daba PASS y la persona corria otro programa.
  # La sugerencia es ln -s y no -sf: -sf pisaria justo el hueco ajeno que install.sh no toca.
  cli_ruta="$(command -v "$cli" 2>/dev/null)"
  if [ -z "$cli_ruta" ]; then
    warn "$cli no se resuelve en tu PATH: ln -s \"$CLAUDE_HOME/bin/$cli\" \"\$HOME/.local/bin/$cli\" y abre una terminal nueva (comprueba que ~/.local/bin esta en el PATH)"
  elif [ "$(readlink -f -- "$cli_ruta")" = "$(readlink -f -- "$CLAUDE_HOME/bin/$cli")" ]; then
    pass "$cli se resuelve en el PATH  (fuente: command -v + readlink -f)"
  else
    warn "$cli del PATH es $cli_ruta, que no es $CLAUDE_HOME/bin/$cli: usa esa ruta o resuelve el conflicto (si retiras el otro: ln -s \"$CLAUDE_HOME/bin/$cli\" \"\$HOME/.local/bin/$cli\")"
  fi
done
# El CLAUDE.md debe importar AGENTS.md: sin el, AGENTS.md esta instalado pero nadie lo lee.
if [ -f "$CLAUDE_HOME/CLAUDE.md" ] && command grep -qE '@[^[:space:]]*AGENTS\.md' "$CLAUDE_HOME/CLAUDE.md"; then
  pass "CLAUDE.md importa AGENTS.md  (fuente: grep @AGENTS.md)"
else
  warn "tu CLAUDE.md no contiene @AGENTS.md: añadelo (la plantilla del kit esta en CLAUDE.kit.md)"
fi

# Un *.kit.md pendiente: el kit ha cambiado y tu CLAUDE.md/AGENTS.md no lo recibio (install.sh no pisa lo que no sabe que es suyo).
for n in CLAUDE AGENTS; do
  if [ -f "$CLAUDE_HOME/$n.kit.md" ] && ! cmp -s "$CLAUDE_HOME/$n.kit.md" "$CLAUDE_HOME/$n.md"; then
    warn "$n.kit.md pendiente: tu $n.md difiere de la version del kit. Compara (diff \"$CLAUDE_HOME/$n.md\" \"$CLAUDE_HOME/$n.kit.md\"); si no lo has editado: cp \"$CLAUDE_HOME/$n.kit.md\" \"$CLAUDE_HOME/$n.md\""
  fi
done

# 2c. Deriva entre lo que el kit trae y lo desplegado. Es WARN y no FAIL: personalizar un
# hook es legitimo. Pero si divergen y no lo sabes, el kit deja de reproducir tu maquina, y
# eso ya paso: dos guards llevaban meses distintos entre el kit y su copia de origen, con la
# version endurecida en un lado y la antigua en el otro, y nadie lo noto.
derivados=0; derivados_lista=""; ausentes=0; no_ejecutables=0
# agents_importado: la ruta de un AGENTS.md que CLAUDE.md importa y que existe. Quien reparte sus reglas en varios
# ficheros (@compartido/AGENTS.md) no tiene $CLAUDE_HOME/AGENTS.md y las lee igual: el import se resuelve como lo
# resuelve Claude Code (relativo al CLAUDE.md, «~/» al HOME). Un import que no lleva a ningun fichero no cuenta.
agents_importado() {
  local p
  [ -f "$CLAUDE_HOME/CLAUDE.md" ] || return 1
  while IFS= read -r p; do
    p=${p#@}
    # shellcheck disable=SC2088  # la «~» es literal: es el texto del import, no una ruta del shell
    case "$p" in "~/"*) p="$HOME/${p#\~/}" ;; /*) ;; *) p="$CLAUDE_HOME/$p" ;; esac
    if [ -f "$p" ]; then printf '%s' "$p"; return 0; fi
  done < <(command grep -oE '@[^[:space:]]*AGENTS\.md' "$CLAUDE_HOME/CLAUDE.md")
  return 1
}
# Presencia completa de los dos arboles que despliega install.sh. -f acepta
# symlinks que resuelven a fichero: las skills proyectadas son personalizacion
# legitima. Los bytes distintos son WARN, nunca FAIL. Los datos de IOC son
# opcionales: su ausencia conserva el aviso especifico de la seccion siguiente.
# assert-install.sh comprueba ademas que una instalacion nueva los haya copiado.
# Los caches Python generados en el fuente no forman parte del inventario.
# settings.json, CLAUDE.md y AGENTS.md se exigen pero no se comparan: install.sh
# fusiona el primero y no pisa los otros dos si ya son tuyos, asi que difieren en
# toda instalacion real y el WARN seria permanente.
for tree in claude sentinel; do
  while IFS= read -r -d '' src; do
    rel="${src#"$KIT/$tree/"}"
    case "$tree" in
      claude) nombre="$rel"; dst="$CLAUDE_HOME/$rel"; comparar=1
        case "$rel" in settings.json|CLAUDE.md|AGENTS.md) comparar=0 ;; esac ;;
      sentinel) nombre="sentinel/$rel"; dst="$CLAUDE_HOME/sentinel/$rel"; comparar=0
        case "$rel" in *.py) comparar=1 ;; esac ;;
    esac
    # Una pieza opcional que no esta instalada no es un fallo (se lista abajo como «opcional, no instalada»).
    if pz="$(opcional_de "$nombre")" && ! pieza_instalada "$CLAUDE_HOME" "$pz"; then continue; fi
    if [ ! -f "$dst" ]; then
      if [ "$nombre" = AGENTS.md ] && imp="$(agents_importado)"; then
        echo "INFO · AGENTS.md no esta en $CLAUDE_HOME: tu CLAUDE.md lo importa desde $imp"
        continue
      fi
      if desact_consta "$nombre"; then
        case "$nombre" in hooks/*|sentinel/*) guard_apagado "$nombre" && continue ;; esac
        echo "INFO · desactivado por ti (consta en .kit-desactivados): $nombre"
        continue
      fi
      ausentes=$((ausentes + 1))
      if [ "$tree" = sentinel ] && [ "$comparar" -eq 0 ]; then continue; fi
      fail "componente obligatorio del kit ausente: $nombre"
      continue
    fi
    if [ -x "$src" ] && [ ! -x "$dst" ]; then
      no_ejecutables=$((no_ejecutables + 1))
      fail "componente obligatorio del kit no ejecutable: $nombre"
    fi
    if [ "$comparar" -eq 1 ] && ! cmp -s "$src" "$dst"; then
      derivados=$((derivados + 1)); derivados_lista="$derivados_lista $nombre"
    fi
  done < <(find "$KIT/$tree" -type d -name __pycache__ -prune -o -type f -print0)
done
opcionales_no=""
for pz in $PIEZAS_OPCIONALES; do pieza_instalada "$CLAUDE_HOME" "$pz" || opcionales_no="$opcionales_no $pz"; done
[ -z "$opcionales_no" ] || echo "INFO · opcional, no instalada:$opcionales_no  (se pide con: bash $KIT/install.sh --con <pieza>)"
if [ "$derivados" -gt 0 ]; then
  warn "$derivados componente(s) desplegados difieren de los del kit ($derivados_lista): compara antes de reinstalar; conserva tus personalizaciones"
elif [ "$ausentes" -eq 0 ] && [ "$no_ejecutables" -eq 0 ]; then
  pass "los componentes desplegados coinciden byte a byte con los del kit (salvo settings.json, CLAUDE.md y AGENTS.md, que son tuyos); inventario completo  (fuente: find + test -f/-x + cmp -s por fichero)"
fi

# 2b. capa de IOCs de Sentinel (opcional -> WARN)
# Se comprueban las MISMAS rutas que busca el hook y en su orden (sentinel_preflight.py:
# <dir del script>/iocs.json -> $CLAUDE_HOME/hooks/iocs.json -> skills/mcp-sentinel/...).
# Antes solo se miraba la segunda, asi que en una instalacion donde sentinel vive FUERA de
# CLAUDE_HOME el WARN era falso: la capa estaba activa con 31 patrones de ruta, 12 de comando
# y 30 de red, y doctor decia que no. Un aviso falso gasta la credibilidad de los verdaderos.
ioc_file=""
ioc_pre="$(jq -r '.hooks // {} | .. | .command? // empty' "$CLAUDE_HOME/settings.json" 2>/dev/null \
           | grep -oE '[^ ]*sentinel_preflight\.py' | head -1)"
ioc_pre="${ioc_pre/\$HOME/$HOME}"
ioc_dir=""
[ -n "$ioc_pre" ] && ioc_dir="$(dirname "$ioc_pre")"
for c in "${ioc_dir:+$ioc_dir/iocs.json}" "$CLAUDE_HOME/sentinel/iocs.json" \
         "$CLAUDE_HOME/hooks/iocs.json" "$CLAUDE_HOME/skills/mcp-sentinel/references/iocs.json"; do
  [ -n "$c" ] && [ -f "$c" ] && { ioc_file="$c"; break; }
done
if [ -n "$ioc_file" ]; then
  pass "Sentinel IOC layer activa: $ioc_file  (fuente: mismo orden de busqueda que el hook)"
elif pieza_instalada "$CLAUDE_HOME" sentinel; then
  warn "Sentinel IOC layer inactiva: falta iocs.json (opcional; ver docs/05-security.md). Los guards de Bash siguen activos."
fi

# 2d. version minima del preflight que exige iocs.json (acoplamiento datos/codigo, E6 #27).
# Un iocs.json nuevo con un preflight viejo no falla: las reglas que el codigo viejo no sabe
# leer (p. ej. las de tuberia al shell, que cuentan con la union de continuaciones) se quedan
# a medias en silencio. Se compara el entero de iocs.json contra PREFLIGHT_VERSION del .py.
if [ -n "$ioc_file" ]; then
  ioc_want="$(jq -r '.min_preflight_version // empty' "$ioc_file" 2>/dev/null)"
  pre_py=""
  for c in "${ioc_file%/*}/sentinel_preflight.py" "$ioc_pre" "$CLAUDE_HOME/sentinel/sentinel_preflight.py"; do
    [ -n "$c" ] && [ -f "$c" ] && { pre_py="$c"; break; }
  done
  case "$ioc_want" in
    ''|*[!0-9]*) ;;
    *) if [ -n "$pre_py" ]; then
         pre_have="$(grep -oE '^PREFLIGHT_VERSION = [0-9]+' "$pre_py" | grep -oE '[0-9]+$' | head -1)"
         pre_have="${pre_have:-1}"
         if [ "$pre_have" -lt "$ioc_want" ]; then
           warn "iocs.json exige sentinel_preflight.py v$ioc_want y el instalado ($pre_py) es v$pre_have: reinstala el kit para alinearlos"
         else
           pass "sentinel_preflight.py v$pre_have cubre lo que exige iocs.json (v$ioc_want)"
         fi
       fi ;;
  esac
fi

# 2e. statusLine: si settings.json la declara, su comando tiene que resolverse.
# Claude Code no avisa de nada aqui: medido en 2.1.258, un exit != 0 o un stdout vacio dejan
# la barra EN BLANCO en silencio y stderr se descarta. Ya paso: una instalacion escribio
# settings.json entero con cp -p y se llevo la clave statusLine por delante; 15 minutos con
# la barra vacia y ni una linea de aviso en ningun sitio.
# Del string del comando se extrae el ejecutable REAL: en "bash ~/.claude/statusline.sh" lo
# que puede faltar es el script, no bash.
# Si no hay statusLine este check calla: el kit instala una, pero quitarla es valido y eso
# no es un defecto. Ejecutarla es solo WARN (con timeout) porque el fallo puede ser del
# entorno de doctor y no de la barra.
# --foreground: sin el, timeout pone la barra en un grupo de fondo y la del kit, que lee el
# ancho con `stty -F /dev/pts/N`, recibe SIGTTOU en un terminal real y se para todo, timeout
# incluido: doctor colgado para siempre (30-oct, v1.7.0; caso I3 de test_doctor_base_url).
sl_cmd="$(jq -r '.statusLine.command // empty' "$CLAUDE_HOME/settings.json" 2>/dev/null)"
# La del kit nombra $HOME/.claude. Con otro CLAUDE_HOME (instalacion de prueba, CI) el script que
# puso install.sh vive en CLAUDE_HOME: sin esto, en una maquina sin ~/.claude, FAIL sobre una
# instalacion correcta, y con ~/.claude se comprobaba (y ejecutaba) el script de otra instalacion.
if [ "$(realpath -m -- "$CLAUDE_HOME")" != "$(realpath -m -- "$HOME/.claude")" ]; then
  # shellcheck disable=SC2016,SC2088  # literales a proposito: se buscan tal cual en el comando
  for p in '$HOME/.claude/' '${HOME}/.claude/' '~/.claude/'; do sl_cmd="${sl_cmd//"$p"/$CLAUDE_HOME/}"; done
fi
if [ -n "$sl_cmd" ]; then
  read -r -a sl_argv <<< "$sl_cmd"
  sl_bin="${sl_argv[0]}"; sl_directo=1
  case "$(basename "$sl_bin")" in
    bash|sh|dash|zsh|python|python3|node)
      for w in "${sl_argv[@]:1}"; do
        case "$w" in -*) ;; *) sl_bin="$w"; sl_directo=0; break ;; esac
      done ;;
  esac
  sl_bin="${sl_bin/#\~/$HOME}"; sl_bin="${sl_bin/\$HOME/$HOME}"
  [[ "$sl_bin" != */* ]] && sl_bin="$(command -v "$sl_bin" 2>/dev/null || echo "$sl_bin")"
  if [ ! -f "$sl_bin" ]; then
    fail "statusLine declarada en settings.json pero su comando no se resuelve: '$sl_cmd' apunta a $sl_bin, que no existe. Claude Code deja la barra en blanco SIN avisar: restaura el fichero o quita la clave statusLine"
  elif [ "$sl_directo" -eq 1 ] && [ ! -x "$sl_bin" ]; then
    fail "statusLine declarada pero $sl_bin no es ejecutable: la barra sale en blanco sin aviso. Corrigelo con: chmod +x \"$sl_bin\""
  else
    sl_out="$(printf '{"hook_event_name":"Status","session_id":"doctor","cwd":"%s","model":{"display_name":"doctor"},"workspace":{"current_dir":"%s","project_dir":"%s"}}' \
              "$PWD" "$PWD" "$PWD" | timeout --foreground 5 bash -c "$sl_cmd" 2>/dev/null)"
    sl_rc=$?
    if [ "$sl_rc" -ne 0 ]; then
      warn "statusLine: '$sl_cmd' salio con codigo $sl_rc sobre un payload JSON de prueba; con ese codigo Claude Code dejaria la barra en blanco sin avisar"
    elif [ -z "$sl_out" ]; then
      warn "statusLine: '$sl_cmd' no imprimio nada sobre un payload JSON de prueba; stdout vacio = barra en blanco, y Claude Code no lo reporta"
    else
      pass "statusLine resuelve a $sl_bin y responde  (fuente: ejecucion con payload JSON minimo y timeout 5)"
    fi
  fi
fi

# 2f. sandbox (opcional, `install.sh --con sandbox`): se informa de si esta activo y de lo que le falta, sin instalar nada.
# Sin la clave y sin la pieza no se dice nada (ya consta como "opcional, no instalada"). Dependencias de sistema:
# bubblewrap (bwrap) y socat; con failIfUnavailable: true, sin ellas Claude Code no arranca; sin esa clave, ejecuta sin sandbox.
sb_activo=0; jq -e '.sandbox.enabled == true' "$CLAUDE_HOME/settings.json" >/dev/null 2>&1 && sb_activo=1
if [ "$sb_activo" -eq 1 ]; then
  sb_falta=""
  for sb_dep in bwrap socat; do
    command -v "$sb_dep" >/dev/null 2>&1 || sb_falta="$sb_falta $sb_dep"
  done
  [ -z "$sb_falta" ] || warn "sandbox activo pero faltan dependencias de sistema:$sb_falta (en Debian/Ubuntu: sudo apt-get install bubblewrap socat; el kit no las instala)"
  jq -e '.sandbox.failIfUnavailable == true' "$CLAUDE_HOME/settings.json" >/dev/null 2>&1 \
    || warn "sandbox activo sin failIfUnavailable: true: si el sandbox no puede arrancar, las ordenes de shell corren SIN sandbox, en silencio"
  jq -e '.sandbox.allowUnsandboxedCommands == false' "$CLAUDE_HOME/settings.json" >/dev/null 2>&1 \
    || warn "sandbox activo sin allowUnsandboxedCommands: false: una orden puede pedir salirse del sandbox"
  [ -n "$sb_falta" ] || pass "sandbox activo, con bwrap y socat disponibles; recuerda que corta git push por SSH y la red privada  (fuente: settings.json .sandbox + command -v)"
elif pieza_instalada "$CLAUDE_HOME" sandbox; then
  warn "la pieza sandbox esta instalada pero settings.json no tiene sandbox.enabled: true: no hay sandbox (revisa tu clave sandbox o reinstala con --con sandbox)"
fi

# 3. agentes
n=$(find "$CLAUDE_HOME/agents" -maxdepth 1 -name '*.md' 2>/dev/null | wc -l | tr -d ' ')
if [ "$n" -ge 1 ]; then
  ajenos=""
  for f in "$CLAUDE_HOME"/agents/*.md; do
    [ -e "$KIT/claude/agents/$(basename "$f")" ] || ajenos="$ajenos $(basename "$f")"
  done
  if [ -n "$ajenos" ]; then
    pass "agentes instalados: $n, de ellos $(echo "$ajenos" | wc -w | tr -d ' ') ajeno(s) al kit:$ajenos  (fuente: find agents/*.md contra kit/claude/agents)"
  else
    pass "agentes instalados: $n  (fuente: find agents/*.md)"
  fi
else
  warn "sin agentes"
fi

# 4. venv de tools (opcional -> WARN)
if [ -x "$HOME/.venvs/tools/bin/python3" ]; then pass "venv tools presente"; else warn "venv tools ausente (opcional; ver docs/02-install.md)"; fi

# 4b. interprete para los hooks Python (sentinel_preflight, write-guard).
# Es FAIL: optional-hook.sh convierte esos hooks en no-op si no hay interprete, asi que sin python3 dos capas
# (Sentinel y write-guard) estan apagadas sin que nada lo diga. Con --sin-python se instala a sabiendas, pero
# doctor no lo da por bueno: el mensaje lleva la orden para arreglarlo.
if [ -x "$HOME/.venvs/tools/bin/python3" ] || command -v python3 >/dev/null 2>&1; then
  pass "interprete para hooks Python disponible  (fuente: venv o python3 del sistema)"
else
  fail "python3 no instalado: Sentinel y write-guard estan APAGADAS (los guards de bash siguen activos). Instala python3 (sudo apt install python3, o brew install python3) y repite"
fi
if grep -q 'write-guard\.py' "$CLAUDE_HOME/settings.json" 2>/dev/null && [ ! -f "$CLAUDE_HOME/hooks/write-guard.py" ]; then
  fail "write-guard.py falta en $CLAUDE_HOME/hooks pero settings.json lo cablea: el hook falla en cada escritura. Repite: bash $KIT/install.sh --apply"
fi

# 5. Enrutado de la API: si algo enruta a un proxy, ese proxy TIENE que contestar.
#
# Esto es un FAIL y no un WARN por una razon medida: este kit distribuia
# ANTHROPIC_BASE_URL=127.0.0.1:8787 en settings.json mientras declaraba Headroom
# como componente opcional de terceros. En una instalacion limpia el puerto
# estaba muerto, Claude Code no podia hablar con la API, y este doctor salia
# "OK (0 FAIL)" porque solo miraba si el binario existia. Un doctor que aprueba
# una instalacion inservible retira la sospecha justo donde hacia falta.
# Cubierto por kit/test/test_doctor_base_url.sh.
#
# Se consulta /readyz y no /health: /health es agregado y se pone en rojo si
# CUALQUIER subcomprobacion falla -- por ejemplo el backend semantico de
# compresion, que es legitimo no instalar. /readyz
# responde a lo unico que decide aqui: puede atender trafico o no.
# La URL que se sondea sale de la MISMA enumeracion de ambitos que cuenta el 5e, y en el
# orden de precedencia real de Claude Code (proyecto local -> proyecto -> usuario). Antes se
# leia solo $CLAUDE_HOME/settings.json y el entorno, y eso reproducia el fallo en abierto que
# describe el parrafo de arriba: con la URL declarada unicamente en
# <proyecto>/.claude/settings.local.json y el puerto muerto, este check no sondeaba nada y
# decia "API directa" mientras el 5e, unas lineas mas abajo, declaraba el enrutado. Dos PASS
# que se contradicen en la misma salida y rc=0, con Claude Code incapaz de hablar con la API.
# managed-settings.json y --settings mandan por encima de todo eso, pero el primero vive
# fuera de CLAUDE_HOME y el segundo es un flag de arranque: doctor no los puede ver.
#
# Se mira el ambito de PROYECTO y no solo el de usuario porque el proyecto es justo donde
# aparecen las fuentes de mas: `headroom wrap` escribe la URL en
# <cwd>/.claude/settings.local.json (wrap.py:1505), no en settings.json. Medido en esta
# maquina: dos fuentes vivas, una de usuario y otra en $CLAUDE_HOME/.claude/, y la version
# anterior de este check solo veia la primera -- acertaba por accidente.
# Los candidatos se enumeran, no se barren: un find por el home es lento y cuenta como
# fuente ficheros que Claude Code no carga (por ejemplo $CLAUDE_HOME/backups/**). La lista
# de proyectos es la que ya mantiene Claude Code en ~/.claude.json, para no inventar una
# fuente de verdad nueva. Se deduplica por ruta porque los ambitos se solapan: con $HOME
# declarado como proyecto, $HOME/.claude/settings.local.json es el MISMO fichero que el de
# usuario, y contarlo dos veces seria un FAIL falso.
rutas_declaradas=0; rutas_detalle=""; rutas_url=""; rutas_origen=""
enumerar_enrutado() {
  local candidatos="" vistas="" d f linea
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    candidatos="$candidatos
$d/.claude/settings.local.json
$d/.claude/settings.json"
  done <<< "$PWD
$CLAUDE_HOME
$(jq -r '.projects // {} | keys[]' "$HOME/.claude.json" 2>/dev/null)"
  candidatos="$candidatos
$CLAUDE_HOME/settings.local.json
$CLAUDE_HOME/settings.json"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case " $vistas " in *" $f "*) continue ;; esac
    vistas="$vistas $f"
    if [ -f "$f" ] && jq -e '.env.ANTHROPIC_BASE_URL' "$f" >/dev/null 2>&1; then
      rutas_declaradas=$((rutas_declaradas + 1))
      linea="$(grep -n ANTHROPIC_BASE_URL "$f" | head -1 | cut -d: -f1)"
      rutas_detalle="$rutas_detalle $f:${linea:-?}"
      if [ -z "$rutas_url" ]; then
        rutas_url="$(jq -r '.env.ANTHROPIC_BASE_URL // empty' "$f" 2>/dev/null)"
        rutas_origen="$f"
      fi
    fi
  done <<< "$candidatos"
}
enumerar_enrutado
base_url="$rutas_url"; base_src="$rutas_origen"
if [ -z "$base_url" ] && [ -n "${ANTHROPIC_BASE_URL:-}" ]; then
  base_url="$ANTHROPIC_BASE_URL"; base_src="tu entorno"
fi
probe_url() { # $1 url -> 0 si algo contesta HTTP
  if command -v curl >/dev/null 2>&1; then
    curl -fsS -m 2 -o /dev/null "$1" 2>/dev/null && return 0
    # Un 4xx/5xx tambien prueba que hay un servidor escuchando.
    curl -sS -m 2 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null | grep -qE '^[1-5][0-9][0-9]$' && return 0
    return 1
  fi
  python3 - "$1" <<'EOF' >/dev/null 2>&1
import sys, urllib.request, urllib.error
try:
    urllib.request.urlopen(sys.argv[1], timeout=2)
except urllib.error.HTTPError:
    pass
except Exception:
    sys.exit(1)
EOF
}
if [ -n "$base_url" ]; then
  if probe_url "${base_url%/}/readyz" || probe_url "${base_url%/}/health" || probe_url "$base_url"; then
    pass "API enrutada a $base_url y el proxy responde  (fuente: GET /readyz)"
  else
    fail "API enrutada a $base_url por $base_src pero ahi no contesta nadie: Claude Code no podra conectar. Arranca el proxy o quita ANTHROPIC_BASE_URL de $base_src"
  fi
elif [ "$rutas_declaradas" -gt 0 ]; then
  # Declarado con la cadena vacia: no enruta a ninguna parte, pero decir "API directa"
  # seria contradecir al 5e en la misma salida, que es justo el fallo que se corrige aqui.
  warn "ANTHROPIC_BASE_URL declarado en$rutas_detalle con valor vacio: no enruta a ninguna parte y deja la clave puesta para quien la lea despues. Quitala"
else
  pass "API directa a Anthropic: sin proxy en medio  (fuente: sin ANTHROPIC_BASE_URL)"
fi

# 5e. Una sola fuente de enrutado (pertenece al check 5; la numeracion de este bloque
# ya venia sin orden). Medido en una maquina real: ANTHROPIC_BASE_URL vivia
# en 5 settings.local.json de proyecto, cada uno con un hook `headroom wrap selfheal` que
# lo reponia en cada arranque, y ninguno declarado. Consecuencias: el enrutado dependia
# del cwd de la sesion (94 % del trabajo de un dia salio sin pasar por el proxy), y
# `headroom doctor` afirmaba "not routed" DENTRO de una sesion enrutada, porque solo mira
# settings.json. Dos fuentes es peor que ninguna: no se puede apagar lo que no se ve.
#
# Se cuenta sobre la enumeracion del check 5 (enumerar_enrutado, arriba): la misma lista que
# decide QUE URL se sondea, para que contar las fuentes y probarlas no puedan discrepar.
if [ "$rutas_declaradas" -gt 1 ]; then
  fail "ANTHROPIC_BASE_URL declarado en $rutas_declaradas ficheros ($rutas_detalle): el enrutado deja de ser una decision unica y sobrevive a que lo quites de uno. Deja solo settings.json"
elif [ "$rutas_declaradas" -eq 1 ]; then
  pass "enrutado declarado en un solo sitio:$rutas_detalle  (fuente: jq sobre settings*.json de usuario, del cwd y de los proyectos de ~/.claude.json)"
fi

# 5a. rtk (opcional -> WARN): filtro de salida de CLI que el kit ya NO cablea
# (el hook `rtk hook claude` se retiró).
if command -v rtk >/dev/null 2>&1; then
  pass "rtk (filtro de salida de CLI) presente  (fuente: command -v rtk)"
else
  warn "rtk no instalado (opcional): el kit no lo cablea -- ningun hook de settings.json lo invoca -- y solo lo deja permitido en permissions.allow; ver docs/08-plugins-mcp-y-skills.md"
fi

# 5b. gitleaks (opcional -> WARN): requerido solo para activar la Capa 2 de
# secretos (hooks/git/pre-commit); la Capa 1 (secret-guard.sh) funciona sin él.
gitleaks_bin=""
if command -v gitleaks >/dev/null 2>&1; then gitleaks_bin="gitleaks"
elif [ -x "$HOME/.local/bin/gitleaks" ]; then gitleaks_bin="$HOME/.local/bin/gitleaks"
fi
if [ -n "$gitleaks_bin" ]; then
  gitleaks_ver="$("$gitleaks_bin" version 2>/dev/null | tr -d '\n')"
  pass "gitleaks presente${gitleaks_ver:+ ($gitleaks_ver)}  (fuente: command -v gitleaks)"
else
  warn "gitleaks no instalado: la Capa 2 de secretos (pre-commit) no puede activarse (ver docs/05-security.md)"
fi

# 5c. marca persistente de checksum de gitleaks no coincidente (ver install.sh)
# install.sh nunca falla por esto (dependencia opcional), pero deja esta marca
# para que quien no vio la salida del instalador se entere igualmente.
if [ -f "$CLAUDE_HOME/.gitleaks-checksum-mismatch" ]; then
  fail "checksum de gitleaks no coincidio en una instalacion anterior: ver $CLAUDE_HOME/.gitleaks-checksum-mismatch (posible ataque a la cadena de suministro; ver CONTRIBUTING.md)"
fi

# 5d. Capa 2 de secretos: core.hooksPath en el repo actual (opcional -> WARN)
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  hooks_path="$(git config --get core.hooksPath 2>/dev/null || true)"
  if [ -n "$hooks_path" ]; then
    pass "Capa 2 activa en este repo: core.hooksPath=$hooks_path  (fuente: git config --get core.hooksPath)"
  else
    warn "Capa 2 de secretos no activada en este repo: core.hooksPath sin configurar (opt-in con: bash $KIT/install.sh --enable-secrets-layer2)"
  fi
else
  warn "no estas dentro de un repo git: no se puede comprobar la Capa 2 (core.hooksPath). Dentro de un repo a proteger: bash $KIT/install.sh --enable-secrets-layer2"
fi

# 5d2. Estado del proyecto actual (ADR 016): .claude/estado/ lleva los prompts de la persona y los informes, y
# nunca va a git. Si no esta ignorado y tiene ficheros sin rastrear, el siguiente `git add -A` los comitea (el
# .gitignore interno con «*» lo crea nucleo_estado_dir; un estado anterior a esa version no lo tiene).
# informes/ crece sin tope propio: avisa al pasar de DOCTOR_INFORMES_MB (50 por omision).
estado_raiz="$(git rev-parse --show-toplevel 2>/dev/null || true)"
# nucleo.md por encima de NUCLEO_TOPE: los SessionStart lo recortan al inyectarlo y se pierde la cola. El tope se
# lee de la lib de hooks (el unico sitio con la cifra; el entorno manda, como en la lib), no se duplica aqui.
nuc_lib="$CLAUDE_HOME/hooks/lib/nucleo.sh"; [ -f "$nuc_lib" ] || nuc_lib="$KIT/claude/hooks/lib/nucleo.sh"
# shellcheck disable=SC2016 # patron literal para sed
nuc_tope="${NUCLEO_TOPE:-$(sed -n 's/^NUCLEO_TOPE=\${NUCLEO_TOPE:-\([0-9][0-9]*\)}.*/\1/p' "$nuc_lib" 2>/dev/null | head -n 1)}"
if [ -n "$estado_raiz" ] && [ -d "$estado_raiz/.claude/estado" ]; then
  estado_suelto="$(git -C "$estado_raiz" ls-files -o --exclude-standard -- .claude/estado 2>/dev/null | head -n 1)"
  if [ -n "$estado_suelto" ]; then
    warn "$estado_raiz/.claude/estado/ no esta ignorado y tiene ficheros sin rastrear (p. ej. $estado_suelto): printf '*\\n' > .claude/estado/.gitignore, o bash $CLAUDE_HOME/bin/handoff --iniciar"
  else
    pass "estado del proyecto ignorado o sin ficheros sueltos  (fuente: git ls-files -o --exclude-standard)"
  fi
  informes_kb="$(du -sk "$estado_raiz/.claude/estado/informes" 2>/dev/null | cut -f1)"
  informes_mb="${DOCTOR_INFORMES_MB:-50}"
  case "$informes_mb" in ''|*[!0-9]*) informes_mb=50 ;; esac
  if [ "${informes_kb:-0}" -gt $((informes_mb * 1024)) ]; then
    warn "$estado_raiz/.claude/estado/informes/ pesa $((informes_kb / 1024)) MB (> $informes_mb MB): archiva o borra los informes que ya no hagan falta"
  fi
  nuc_bytes="$(wc -c 2>/dev/null < "$estado_raiz/.claude/estado/nucleo.md" | tr -d ' ')"
  case "${nuc_tope:-x}${nuc_bytes:-x}" in *[!0-9]*) ;; *)
    if [ "$nuc_bytes" -gt "$nuc_tope" ]; then
      warn "$estado_raiz/.claude/estado/nucleo.md pesa $nuc_bytes B (> NUCLEO_TOPE $nuc_tope): se recorta al inyectarlo y pierdes la cola; cierra lo hecho a diario.md con handoff"
    fi ;;
  esac
fi
# Mismo aviso para los nucleos que el kit ya enumera: las ranuras de sesion y las raices registradas (nucleo_registrar).
# Sin rastreo de disco. WARN con el recuento y los 3 peores; la lib se carga en un subshell.
case "$nuc_tope" in ''|*[!0-9]*) ;; *)
  nuc_pesados="$(
    HOME="$(dirname "$CLAUDE_HOME")"
    # shellcheck source=/dev/null
    . "$nuc_lib" 2>/dev/null || exit 0
    for f in "$CLAUDE_HOME"/estado/sesiones/*/nucleo.md; do [ -f "$f" ] && [ ! -L "$f" ] && echo "$f"; done
    while IFS= read -r r; do
      case $r in /*) ;; *) continue ;; esac
      d="$(nucleo_estado_leer "$r" 2>/dev/null)" && [ -f "$d/nucleo.md" ] && echo "$d/nucleo.md"
    done 2>/dev/null < "$CLAUDE_HOME/estado/raices"
  )"
  nuc_pesados="$(printf '%s\n' "$nuc_pesados" | sort -u | while IFS= read -r f; do
    [ -n "$f" ] || continue
    b="$(wc -c < "$f" 2>/dev/null | tr -d ' ')"
    [ "${b:-0}" -gt "$nuc_tope" ] && printf '%s\t%s\n' "$b" "$f"
  done | sort -rn)"
  if [ -n "$nuc_pesados" ]; then
    nuc_n="$(printf '%s\n' "$nuc_pesados" | wc -l | tr -d ' ')"
    nuc_top3="$(printf '%s\n' "$nuc_pesados" | head -n 3 | awk -F'\t' '{ printf "%s%s (%s B)", (NR > 1 ? ", " : ""), $2, $1 }')"
    warn "$nuc_n nucleo(s) por encima de NUCLEO_TOPE ($nuc_tope B): se recortan al inyectarlos; peores: $nuc_top3; cierra lo hecho a diario.md con handoff"
  fi ;;
esac

# 5d3. Memoria automatica (~/.claude/projects/*/memory). Claude Code carga al arrancar solo las primeras 200
# lineas o 25 KB de MEMORY.md, lo que llegue antes (code.claude.com/docs/en/memory, «Storage location»/auto memory;
# medido 2026-10-26): lo de mas allá no se carga. Se avisa al 75 % de ese limite (150 lineas, 20 KB) para
# dar margen antes de perder contenido. Un .md sin linea en el indice no se encuentra nunca, y un enlace roto
# promete algo que no existe. Todo WARN: la memoria es de la persona y borrarla no es cosa de doctor.
for mem in "$CLAUDE_HOME"/projects/*/memory; do
  [ -d "$mem" ] || continue
  idx="$mem/MEMORY.md"; idx_txt=""; [ -f "$idx" ] && idx_txt="$(cat "$idx")"
  proy="$(basename "$(dirname "$mem")")"; sin=""; rotos=""
  for f in "$mem"/*.md; do
    [ -e "$f" ] || continue
    base="${f##*/}"; [ "$base" = MEMORY.md ] && continue
    # El índice también enlaza por slug entre corchetes, sin .md: «- [slug] …».
    case "$idx_txt" in *"$base"* | *"[${base%.md}]"*) ;; *) sin="$sin $base" ;; esac
  done
  while IFS= read -r l; do
    l="${l#\](}"; l="${l%)}"
    [ -e "$mem/$l" ] || rotos="$rotos $l"
  done < <(printf '%s\n' "$idx_txt" | grep -oE '\]\([^):#]+\.md\)')
  sin="${sin# }"; rotos="${rotos# }"
  [ -n "$sin" ] && warn "memoria $proy: $(wc -w <<<"$sin" | tr -d ' ') .md sin linea en MEMORY.md (p. ej. ${sin%% *}): añade su linea al indice o borra el fichero si sobra"
  [ -n "$rotos" ] && warn "memoria $proy: MEMORY.md enlaza a ficheros que no existen ($(wc -w <<<"$rotos" | tr -d ' '); p. ej. ${rotos%% *}): quita o corrige esas lineas"
  if [ -f "$idx" ]; then
    idx_l="$(wc -l < "$idx" | tr -d ' ')"; idx_b="$(wc -c < "$idx" | tr -d ' ')"
    if [ "$idx_l" -gt 150 ] || [ "$idx_b" -gt 20480 ]; then
      warn "memoria $proy: MEMORY.md tiene $idx_l lineas y $idx_b B; Claude Code solo carga 200 lineas o 25 KB: una linea por entrada, detalle a ficheros aparte, y funde o borra las obsoletas"
    fi
  fi
done

# 5d4. Worktrees del repo actual que ya no sirven: prunable (su directorio desaparecio) o en detached bajo /tmp (las
# revisiones desechables; medido 2026-10-26 en setup-claude-code: 3 prunable y 3 detached en /tmp/rev-D de 18). Solo
# mira el repo actual (un git, sin barrer proyectos); los worktrees vivos de otras sesiones no se tocan ni se avisan.
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  wt_malos="$(git worktree list --porcelain 2>/dev/null | awk '
    function flush() { if (p != "" && (pr || (det && p ~ /^\/tmp\//))) printf " %s", p; p = ""; pr = 0; det = 0 }
    /^worktree / { flush(); p = substr($0, 10) }
    /^detached$/ { det = 1 }
    /^prunable/ { pr = 1 }
    END { flush() }')"
  if [ -n "$wt_malos" ]; then
    warn "worktrees prunable o en detached bajo /tmp:$wt_malos: git worktree prune borra los prunable; los de /tmp, con git worktree remove si ya no los usas"
  fi
fi

# 5e. Oráculo de efectividad (1.10.0): ¿hay cifras de uso real recientes? WARN, no FAIL: medir es cosa de la
# persona, pero sin fila reciente la próxima release saldría sin «### Cifras» (test_changelog_cifras.sh). En una
# instalación limpia no hay sesiones que medir y no se avisa.
ef_tsv="$CLAUDE_HOME/session-logs/efectividad.tsv"
ef_n=$(find "$CLAUDE_HOME/projects" -mindepth 2 -maxdepth 2 -name '*.jsonl' 2>/dev/null | wc -l | tr -d ' ')
if [ "$ef_n" -eq 0 ]; then
  pass "efectividad: aun sin sesiones que medir  (fuente: projects/*/*.jsonl)"
elif [ -s "$ef_tsv" ] && [ "$(wc -l < "$ef_tsv" | tr -d ' ')" -gt 1 ]; then
  ef_ult="$(tail -n 1 "$ef_tsv" | cut -f1)"; ef_ult="${ef_ult%%T*}"
  ef_dias=$(( ( $(date +%s) - $(date -d "$ef_ult" +%s 2>/dev/null || echo 0) ) / 86400 ))
  if [ "$ef_dias" -le 35 ]; then
    pass "efectividad: cifras de uso real registradas hace $ef_dias dias  (fuente: session-logs/efectividad.tsv)"
  else
    warn "efectividad: la ultima fila de efectividad.tsv tiene $ef_dias dias: ejecuta 'efectividad --registrar' antes de la proxima release"
  fi
else
  warn "efectividad: $ef_n sesiones y ninguna cifra registrada: ejecuta 'efectividad --registrar' (las cifras van al CHANGELOG de cada release)"
fi

# 6. gate de secretos sobre el kit
if bash "$KIT/scan-secrets.sh" "$KIT" >/dev/null 2>&1; then pass "kit sin secretos  (fuente: scan-secrets.sh)"; else fail "scan-secrets detectó material sensible en el kit"; fi

echo "== $( [ "$fails" -eq 0 ] && echo 'OK (0 FAIL)' || echo "$fails FAIL" ) =="
[ "$fails" -eq 0 ]
