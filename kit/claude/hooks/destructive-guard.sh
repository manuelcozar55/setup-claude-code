#!/bin/bash
# destructive-guard.sh — Blocks rm-rf on sensitive paths, git reset --hard, git clean
# QUE-HACE: Deniega rm -rf de rutas sensibles (home, /, .., comodines, enlaces), find -delete amplio, git reset --hard y git clean; deja pasar rm -rf de un directorio de build probado (CC_SAFE_DELETE_DIRS) y el texto que solo menciona esos comandos; CC_ALLOW_DESTRUCTIVE=1 lo apaga.
# Source: yurukusa/claude-code-hooks (MIT)
# WSL2 note: rm -rf follows NTFS junctions — can delete far beyond target directory
# Protocol: exit 2 = block

INPUT=$(cat)
# shellcheck disable=SC2034  # lo lee guardlog (lib/guardlog.sh)
GUARDLOG_PAYLOAD=$INPUT
# El escape hatch declarado se atiende ANTES del fail-closed de abajo: quien pone
# CC_ALLOW_DESTRUCTIVE=1 ya ha apagado este guard a proposito, y no necesita jq para eso.
[[ "${CC_ALLOW_DESTRUCTIVE:-0}" == "1" ]] && exit 0

# Fail-closed: sin jq no hay decision posible, y permitir en silencio apagaba toda la
# Capa 1 sin un mensaje. Denegar puede frenar trabajo legitimo, y por eso install.sh
# exige jq en una puerta de dependencia: llegar aqui sin el es una instalacion incompleta.
if ! command -v jq >/dev/null 2>&1; then
  echo "BLOCKED (fail-closed): falta jq en el PATH, asi que destructive-guard no puede leer el comando." >&2
  echo "Instala jq (apt install jq) y reintenta." >&2
  echo "Que hacer: instala jq (sudo apt install jq / brew install jq) y reintenta." >&2
  exit 2
fi
if ! COMMAND=$(echo "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null); then
  echo "BLOCKED (fail-closed): el payload de PreToolUse no es JSON parseable; destructive-guard no puede leer el comando." >&2
  echo "Que hacer: reintenta; si se repite es un fallo de Claude Code, no de tu comando." >&2
  exit 2
fi
[[ -z "$COMMAND" ]] && exit 0

log_block() {
  local logfile="${CC_BLOCK_LOG:-$HOME/.claude/audit-logs/blocked-commands.log}"
  mkdir -p "$(dirname "$logfile")" 2>/dev/null
  echo "[$(date -Iseconds)] BLOCKED: $1 | cmd: $COMMAND" >> "$logfile" 2>/dev/null
  guardlog destructive-guard.sh deny "$1"
}

# El texto se normaliza con la lib comun: continuaciones unidas y comentarios quitados SOLO fuera
# de comillas (el sed anterior cortaba en el `#` de `git commit -m "fix #12" && git reset --hard`).
# Un comentario de verdad sigue sin poder voltear la exencion de directorio seguro ni esconderse
# tras un ancla de final (un decoy `... # tmp` tras un rm sobre /etc).
# shellcheck source=SCRIPTDIR/lib/cmdnorm.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/cmdnorm.sh" || { echo "BLOCKED (fail-closed): falta lib/cmdnorm.sh; reinstala el kit. Que hacer: reinstala el kit (./install.sh --apply)." >&2; exit 2; }
cmdn_oversize "$COMMAND" && exit 0
# Los Checks 1-3 miran el texto de las ORDENES (CMDN_EXEC): el mensaje de un commit, el patron de un grep, el argumento de un
# echo y el cuerpo de un heredoc que solo guarda texto no son ordenes y ya no disparan el guard.
if ! cmdn_parse "$COMMAND"; then
  echo "BLOCKED (fail-closed): awk no pudo normalizar el comando; destructive-guard no puede evaluarlo." >&2
  echo "Que hacer: comprueba que awk (mawk o gawk) esta instalado y reintenta con un comando mas corto." >&2
  exit 2
fi
COMMAND_SCAN=$CMDN_EXEC

# Check 1: rm -rf on sensitive paths. ~ and .. are matched even when followed by
# more text (previously end-anchored, so a trailing token defeated detection).
# Las formas largas (--recursive/--force) van en la clase de opciones: solo se aceptaban
# grupos de flags cortos, asi que `rm --recursive --force /home/usuario/docs` no
# emparejaba la ruta sensible y salia limpio de los cinco guards.
# La raiz `/` exige al menos una opcion: `rm / 2` dentro de un script (variable rm) es una division.
RM_SENS_RX='rm\s+(((-[rf]+|--recursive|--force)\s+)+(\/$|\/\s|\/[^a-z])|((-[rf]+|--recursive|--force)\s+)*(\/home|\/etc|\/usr|\/var|\/root|\/boot|~|\.\.($|[^[:alnum:]_.-])))'
# Sin -r un rm no borra directorios: `rm ~/x.log` o `rm -f ../x.db` borran esos ficheros y `rm ~`, `rm ..` o `print(rm / 2)` fallan o no
# son un rm. La ruta sensible pesa si el rm es recursivo, si una opcion no se ve (`$F`) o si un comodin vacia la raiz, el home o el padre.
# Exencion `rm-sin-recursivo` (test/fixtures/guards-exenciones.txt). Un `alias`, una `function` o un `rm()` en la orden pueden redefinir rm:
# entonces todo rm cuenta como recursivo. Las opciones van por lista cerrada (-f -i -I -v -d y sus largas): cualquier otra cuenta como -r.
# Igual una variable en un argumento o una sustitucion en la orden (el parser saca `...` y $( ) de la palabra): al partirse traen opciones.
RM_REDEF_RX='(^|[^[:alnum:]_-])(alias|function)([^[:alnum:]_-]|$)|(^|[^[:alnum:]_.-])rm[[:space:]]*\(\)'
rm_tree() {
  local a
  # shellcheck disable=SC2016  # `$(` es el TEXTO de la orden.
  [[ $COMMAND =~ $RM_REDEF_RX || $COMMAND == *'`'* || $COMMAND == *'$('* ]] && return 0
  for a in "$@"; do
    case $a in
      --) return 1 ;;
      *['$`']*) return 0 ;;
      --force|--verbose|--dir|--interactive|--interactive=*|--one-file-system|--preserve-root|--preserve-root=*) ;;
      --*) return 0 ;;
      -?*) [[ ${a:1} == *[!fiIvd]* ]] && return 0 ;;
    esac
  done
  return 1
}
# rm_grave: lo que ni sin -r pasa. Una ruta absoluta fuera de /home (el sistema, /mnt/c), una credencial o un comodin que vacia el home
# (`~/*`, `~user/*`, `$HOME/*`, `/home/<usuario>/*`), el padre o un directorio de primer nivel.
# Un operando con `/` final es un directorio, que sin -r no se borra (`print(rm / 2)` en un heredoc de python).
rm_grave() {
  local d=${1%/*}
  [[ $1 == */ ]] && return 1
  [[ $1 == /* && $1 != /home/* ]] && return 0
  case $1 in *.ssh*|*.gnupg*|*.aws*|*.azure*|*.kube*|*.docker*|*gcloud*|*.netrc*|*.pgpass*|*.npmrc*|*.git-credentials*|*.env*|*secrets.*) return 0 ;; esac
  [[ $1 == */* && ${1##*/} == *['*?[']* ]] || return 1
  # shellcheck disable=SC2016  # `$HOME` es el TEXTO del operando.
  case $d in '$HOME'|'${HOME}'|..|*/..) return 0 ;; esac
  [[ $d == /home/* ]] && d=/${d#/home/}
  [[ ( $d == /* || $d == '~'* ) && ${d:1} != */* ]]
}
if echo "$COMMAND_SCAN" | grep -qE "$RM_SENS_RX"; then
  # La exencion de un directorio de build es del OPERANDO de ese rm, no de una palabra `build`/`dist`/`tmp` en cualquier otra
  # parte de la orden (`flock l rm -rf ~/x; ls build/`). Si el regex salta y no se logra atribuir a ningun operando, se bloquea.
  SAFE=1; HIT=0
  while IFS= read -r m; do
    m=${m//[\'\"\`]/}
    read -ra W <<<"$m"
    rm_tree "${W[@]:1}" && TREE=1 || TREE=0
    for a in "${W[@]:1}"; do
      [[ $a == -* ]] && continue
      echo "rm $a" | grep -qE "$RM_SENS_RX" || continue
      HIT=1
      (( TREE )) || rm_grave "$a" || continue
      cmdn_rm_proof "$a" || SAFE=0
    done
  done < <(echo "$COMMAND_SCAN" | grep -oE '(^|[^[:alnum:]_.-])rm[[:space:]][^;&|]*')
  (( HIT )) || SAFE=0
  if (( SAFE == 0 )); then
    log_block "rm on sensitive path"
    echo "BLOCKED: rm on sensitive path (WSL2 risk: NTFS junctions can delete beyond target)." >&2
    echo "Command: $COMMAND" >&2
    echo "Que hacer: borra una ruta concreta del proyecto (rm -rf build dist) o un directorio de build conocido; si de verdad quieres borrar esa ruta, ejecutalo tu con ! en la sesion." >&2
    exit 2
  fi
fi

# Check 2: git reset --hard
if echo "$COMMAND_SCAN" | grep -qE '^\s*git\s+reset\s+--hard|[;&|]\s*git\s+reset\s+--hard'; then
  log_block "git reset --hard"
  echo "BLOCKED: git reset --hard discards all uncommitted changes." >&2
  echo "Consider: git stash, or git reset --soft" >&2
  echo "Que hacer: git stash para guardar los cambios o git reset --soft; si quieres descartarlos de verdad, ejecutalo tu con ! en la sesion." >&2
  exit 2
fi

# Check 3: git clean -fd. Un grupo de banderas con `n` (-nd, -dn, -fdn) es simulacion, como `-n -d`: no casa.
# Una simulacion con las banderas sueltas (`-d -n`, `-f -n`) o con `--dry-run` detras de `-fd` tambien lo es, y su veredicto es del Check 5
# (ultima opcion gana). Aqui solo se aparta un segmento con una `-n`/`--dry-run` ANTES de `--` y sin nada que la ponga en duda: `--no-d...`,
# un `-e`/`--exclude` (ahi `-n` es el patron, no una bandera), ni `$`, comilla invertida o parentesis (una sustitucion lleva otro git clean).
CLEAN_FORCE_RX='(^|[;&|])\s*git\s+clean\s+-[a-mo-z]*[fd][a-mo-z]*([[:space:]]|$)'
CLEAN_DRY_RX='(^|[[:space:]])(-[a-df-zA-Z]*n[a-df-zA-Z]*|--dry-run)([[:space:]]|$)'
CLEAN_DOUBT_RX='(^|[[:space:]])(--no-d|--exclude|-[A-Za-z]*e)'
CLEAN_HIT=0
while IFS= read -r clean_seg; do
  grep -qE "$CLEAN_FORCE_RX" <<<"$clean_seg" || continue
  clean_opts=${clean_seg%% -- *}
  if [[ $clean_opts =~ $CLEAN_DRY_RX && ! $clean_opts =~ $CLEAN_DOUBT_RX && $clean_seg != *['$`()']* ]]; then continue; fi
  CLEAN_HIT=1; break
done < <(grep -oE '(^|[;&|])\s*git\s+clean\s+[^;&|]*' <<<"$COMMAND_SCAN")
if (( CLEAN_HIT )); then
  log_block "git clean"
  echo "BLOCKED: git clean removes untracked files permanently." >&2
  echo "Run: git clean -n (dry run) first to verify what would be deleted." >&2
  echo "Que hacer: git clean -n (simulacion) para ver que borraria; si quieres borrar de verdad, ejecutalo tu con ! en la sesion." >&2
  exit 2
fi

# Check 4: find -delete on broad paths (WSL2 junction risk). Va sobre tokens, no sobre el texto: la
# regex se evitaba con `find -L .`, `find '.'`, `find ../..` o `find /etc`, y a la vez bloqueaba
# `find . -name '*.pyc' -delete` y hasta un `echo` o un mensaje de commit que lo citara. La ruta son
# los operandos entre las opciones iniciales de find (-H -L -P -O<n> -D x --) y el primer token de
# expresion (-..., `(`, `!`); sin ruta, `.`. Tres familias, con la ruta normalizada (`./.` es `.`):
#   - cwd (`.`, y `*`, `.*`, `{a,b}`... o `./*`, que son su contenido): bloquea salvo que la expresion filtre por nombre
#     o ruta (-name, -path, -regex...).
#   - amplia (`..` y lo que sube de el, `~`, `$HOME`, `/`, `/*`, un solo componente absoluto como
#     /etc, y todo /home/... y /mnt/...): bloquea siempre, con filtro o sin el.
#   - resto (`build`, `./build`, `/tmp/x`): pasa, decision ya declarada.
# Como en branch-guard.sh, la cadena de un `bash -c`, `ssh`, `xargs`... se vuelve a normalizar, hasta
# 3 niveles (un cuarto con -delete se bloquea); git y lo que solo muestra texto (echo, grep...) no cuentan: ahi `find` es prosa.
# shellcheck disable=SC2088,SC2016  # `~` y `$HOME` son el TEXTO del operando, no se expanden.
find_path_class() {
  local c abs=0
  local -a parts out=()
  case $1 in '~'*|'$HOME'|'$HOME/'*|'${HOME}'|'${HOME}/'*) FCLASS=amplia; return ;; esac
  [[ $1 == /* ]] && abs=1
  IFS=/ read -ra parts <<<"$1"
  for c in "${parts[@]}"; do
    case $c in
      ''|.) ;;
      ..) if (( ${#out[@]} )) && [[ ${out[-1]} != .. ]]; then unset 'out[-1]'; elif (( ! abs )); then out+=(..); fi ;;
      *) out+=("$c") ;;
    esac
  done
  if (( abs )); then
    if (( ${#out[@]} <= 1 )) || [[ ${out[0]} == home || ${out[0]} == mnt ]]; then FCLASS=amplia; else FCLASS=resto; fi
  elif (( ${#out[@]} == 0 )) || [[ ${#out[@]} == 1 && ${out[0]} == *['*?[{']* ]]; then FCLASS=cwd
  elif [[ ${out[0]} == .. ]]; then FCLASS=amplia
  else FCLASS=resto
  fi
}
# Cada cadena anidada cuesta un awk (~3 ms): sin tope, 14 KB de `x find;` eran 7 s de CPU, y un guard
# que pasa de su timeout deja ejecutar el comando ENTERO. Solo se vuelve a normalizar la cadena que
# lleva -delete, y pasadas 16 se bloquea: fallar cerrado.
NEST=0
# `find ... | xargs rm` borra lo que find lista sin llevar -delete: la salida de find es el operando.
destructive_name() {
  case ${1##*/} in rm|unlink|shred) return 0 ;; esac
  return 1
}
shell_rm() {
  local depth=$1 seg i inner rc
  local -a T segs saved
  segs=("${CMDN_SEGS[@]}")
  for seg in "${segs[@]}"; do
    cmdn_fields "$seg"
    destructive_name "${T[1]:-}" && return 0
    case ${T[1]:-} in sh|bash) ;; *) continue ;; esac
    inner=
    for (( i = 2; i < ${#T[@]}; i++ )); do
      if [[ ${T[i]} == -*c* ]]; then inner=${T[i+1]:-}; break; fi
    done
    [[ -n $inner ]] || continue
    (( depth < 3 && ++NEST <= 16 )) || return 2
    saved=("${CMDN_SEGS[@]}")
    cmdn_parse "$inner" || { CMDN_SEGS=("${saved[@]}"); continue; }
    shell_rm $(( depth + 1 )); rc=$?
    CMDN_SEGS=("${saved[@]}")
    (( rc == 1 )) || return $rc
  done
  return 1
}
xargs_rm() {
  local seg a i k inner rc
  local -a T saved
  for seg in "${CMDN_SEGS[@]}"; do
    [[ $seg == *xargs* ]] || continue
    cmdn_fields "$seg"
    [[ ${T[1]:-} == xargs ]] || continue
    for (( i = 2; i < ${#T[@]}; i++ )); do
      a=${T[i]}
      destructive_name "$a" && return 0
      case ${a##*/} in sh|bash) ;; *) continue ;; esac
      inner=
      for (( k = i + 1; k < ${#T[@]}; k++ )); do
        if [[ ${T[k]} == -*c* ]]; then inner=${T[k+1]:-}; break; fi
      done
      [[ -n $inner ]] || continue
      (( ++NEST <= 16 )) || return 2
      saved=("${CMDN_SEGS[@]}")
      cmdn_parse "$inner" || { CMDN_SEGS=("${saved[@]}"); continue; }
      shell_rm 1; rc=$?
      CMDN_SEGS=("${saved[@]}")
      (( rc == 1 )) || return $rc
    done
  done
  return 1
}
PIPED=0; XRM=0
find_delete() {
  local depth=$1 seg a i k inner del filt unf rc
  local -a T segs paths
  segs=("${CMDN_SEGS[@]}")
  for seg in "${segs[@]}"; do
    [[ $seg == *find* && ( $seg == *-delete* || $seg == *-exec* || $XRM == 1 ) ]] || continue
    cmdn_fields "$seg"
    if [[ ${T[1]:-} != find ]]; then
      # Un echo/printf que va a `| bash` no es prosa: su texto es la orden.
      case ${T[1]:-} in
        git) continue ;;
        echo|printf|grep|egrep|fgrep|rg|sed|awk|cat|man|type|which|less|head|tail|test|'[') (( PIPED )) || continue ;;
      esac
      for (( i = 2; i < ${#T[@]}; i++ )); do
        a=${T[i]}
        [[ $a == *find* ]] || continue
        inner=$a
        [[ $a == find || $a == */find ]] && printf -v inner '%s ' "${T[@]:i}"
        case ${T[1]:-} in
          python*|perl|ruby|node|php) cmdn_code_inner "$a" find && inner=$REPLY ;;
          echo|printf) inner=${inner//\\n/$'\n'} ;;
        esac
        [[ $inner == *-delete* || $inner == *-exec* ]] || continue
        (( depth < 3 && ++NEST <= 16 )) || return 2
        cmdn_parse "$inner" || continue
        find_delete $(( depth + 1 )); rc=$?
        (( rc == 1 )) || return $rc
      done
      continue
    fi
    k=2
    while (( k < ${#T[@]} )); do
      case ${T[k]} in
        -H|-L|-P|-O*) k=$(( k + 1 )) ;;
        -D) k=$(( k + 2 )) ;;
        --) k=$(( k + 1 )); break ;;
        *) break ;;
      esac
    done
    paths=()
    while (( k < ${#T[@]} )); do
      case ${T[k]} in -*|'('|'!') break ;; esac
      paths+=("${T[k]}"); k=$(( k + 1 ))
    done
    # El filtro solo acota el borrado si va ANTES de -delete (find evalua de izquierda a derecha) y la
    # expresion no lo invierte ni lo puentea: `-o`, `,`, `!`, `-not` y `-prune` hacen que -delete alcance
    # justo lo que el filtro excluia o a todo; `-name '*'` filtra nada.
    del=0; filt=0; unf=0
    for (( i = k; i < ${#T[@]}; i++ )); do
      case ${T[i]} in
        -delete) del=1; (( filt )) || unf=1 ;;
        -exec|-execdir)
          destructive_name "${T[i+1]:-}" && { del=1; (( filt )) || unf=1; }
          ;;
        -o|-or|,|'!'|-not|-prune) unf=1 ;;
        -name|-iname|-path|-ipath|-wholename|-iwholename|-regex|-iregex)
          [[ ${T[i+1]:-} == '*' ]] || filt=1
          i=$(( i + 1 )) ;;
      esac
    done
    (( del || XRM )) || continue
    (( filt && ! unf )) || filt=0
    (( ${#paths[@]} )) || paths=(.)
    for a in "${paths[@]}"; do
      find_path_class "$a"
      [[ $FCLASS == amplia ]] && return 0
      [[ $FCLASS == cwd ]] && (( ! filt )) && return 0
    done
  done
  return 1
}
# La vuelta a normalizar pisa CMDN_SEGS, y el Check 5 lo necesita intacto.
xargs_rm; rc_xrm=$?
if (( rc_xrm == 0 )); then
  XRM=1
elif (( rc_xrm == 2 )); then
  log_block "find deletion nested too deep"
  echo "BLOCKED: mas de 3 niveles o 16 comandos anidados (bash -c, ssh, xargs...) con find -delete: no caben en el timeout del guard; dividelo en comandos cortos." >&2
  echo "Que hacer: parte el comando en pasos mas cortos y ejecutalos por separado." >&2
  exit 2
fi
if [[ $COMMAND_SCAN == *find* && ( $COMMAND_SCAN == *-delete* || $COMMAND_SCAN == *-exec* || $XRM == 1 ) ]]; then
  segs0=("${CMDN_SEGS[@]}")
  cmdn_pipes_to_shell && PIPED=1
  find_delete 0; rc_find=$?
  if (( rc_find == 0 )); then
    log_block "find -delete on broad path"
    echo "BLOCKED: find -delete on broad path (WSL2 junction risk)." >&2
    echo "Que hacer: acota find a un directorio del proyecto (find build -name '*.tmp' -delete) o ejecutalo tu con ! en la sesion." >&2
    exit 2
  fi
  if (( rc_find == 2 )); then
    log_block "find -delete nested too deep"
    echo "BLOCKED: mas de 3 niveles o 16 comandos anidados (bash -c, ssh, xargs...) con find -delete: no caben en el timeout del guard; dividelo en comandos cortos." >&2
    echo "Que hacer: parte el comando en pasos mas cortos y ejecutalos por separado." >&2
    exit 2
  fi
  CMDN_SEGS=("${segs0[@]}")
fi

# Check 5: el mismo conjunto sobre cada comando simple ya normalizado (tokens descomillados, sin
# prefijos sudo/env/command/nice/timeout ni ruta de ejecutable, sin opciones globales de git).
# Los checks de arriba siguen mirando el texto porque su patron no esta anclado y por eso ven
# tambien lo que va dentro de un `bash -c "..."`; este cubre las grafias que sacaban el comando del
# patron: `git -C dir reset --hard`, `sudo git clean --force -d`, `rm -rv`, `rm -R`, `rm -rf --`.
# Un `bash -c "..."`, `sh -c` o `eval` con el texto a la vista se vuelve a normalizar (hasta 3 niveles de anidamiento): sin eso
# `bash -c "git reset --hard"` pasaba los cinco guards. `bash -c "$X"` (valor construido antes) sigue siendo un limite.
# Igual la orden de `xargs` y la de `find -exec`, la que siguen `busybox`, `flock`, `watch`, `taskset` y `parallel`, el texto de un
# here-string o de un `echo ... | bash` y un `-c alias.x=...` de git. `ssh host '...'` no: corre en otra maquina y queda fuera (SECURITY.md).
# El tope es de PROFUNDIDAD (el cuarto nivel falla cerrado). Para no gastar un awk por envoltorio, solo se baja a un texto que menciona
# rm o un git con reset/clean/alias (con las comillas quitadas: `git "res""et"`), y un texto ya analizado no se repite. El contador de
# textos distintos (NEST5, tope 100) solo protege el timeout del guard: un guard que se pasa de tiempo deja ejecutar el comando entero.
NEST5=0
declare -A SEEN5=()
r2_wants() {
  local s=${1//[\"\'\\]/}
  [[ $s =~ (^|[^[:alnum:]_])rm([^[:alnum:]_]|$) ]] && return 0
  [[ $s =~ (^|[^[:alnum:]_])git([^[:alnum:]_]|$) && ( $s == *reset* || $s == *clean* || $s == *[aA][lL][iI][aA][sS]* ) ]]
}
# El programa de un `sh -c`: la primera agrupacion corta con `c` (`-c`, `-lc`), sin contar las largas (`--norc`) ni el valor de -o/-O;
# un `--` tras `-c` no es el programa. REPLY = el programa; rc 1 si no hay.
shell_prog() {
  local i
  for (( i = 2; i < ${#T[@]}; i++ )); do
    case ${T[i]} in
      --rcfile|--init-file|-o|-O|+o|+O) i=$(( i + 1 )) ;;
      --*|+*) ;;
      -*c*) REPLY=${T[i+1]:-}; [[ $REPLY == -- ]] && REPLY=${T[i+2]:-}; [[ -n $REPLY ]]; return ;;
    esac
  done
  return 1
}
# Un shell sin `-c` y sin fichero de script lee su programa de la entrada: devuelve en REPLY el here-string (vacio si no hay); rc 1 si
# lleva un operando (un script, `<` fichero), y entonces no se sabe que lee.
shell_stdin() {
  local i here=
  for (( i = 2; i < ${#T[@]}; i++ )); do
    case ${T[i]} in
      '<<<') here=${T[i+1]:-}; i=$(( i + 1 )) ;;
      '<<<'*) here=${T[i]#'<<<'} ;;
      -*|+*) ;;
      *) return 1 ;;
    esac
  done
  REPLY=$here
}
nested_deny() {
  log_block "nested too deep"
  echo "BLOCKED: mas de 3 niveles de anidamiento (o 100 textos distintos) con rm o git destructivo (bash -c, eval...): no caben en el timeout del guard." >&2
  echo "Que hacer: parte el comando en pasos mas cortos y ejecutalos por separado." >&2
  exit 2
}
# Baja a un texto que se ejecutara: $1 = profundidad actual, $2 = el texto. Deja CMDN_SEGS como estaba.
r2_descend() {
  local -a saved
  r2_wants "$2" || return 0
  (( $1 < 3 )) || nested_deny
  [[ -z ${SEEN5[$2]:-} ]] || return 0
  SEEN5[$2]=1
  (( ++NEST5 <= 100 )) || nested_deny
  saved=("${CMDN_SEGS[@]}")
  if cmdn_parse "$2"; then check5 $(( $1 + 1 )); fi
  CMDN_SEGS=("${saved[@]}")
}
check5() {
  local depth=$1 seg a dd force dry skip inner i k g pt tree prev=''
  local -a T segs gopts
  segs=("${CMDN_SEGS[@]}")
for seg in "${segs[@]}"; do
  [[ $seg == *rm* || $seg == *git* || -n $prev ]] || continue
  cmdn_fields "$seg"
  pt=$prev; prev=
  case ${T[1]:-} in
    echo|printf)
      # Su texto es una orden si lo recibe un shell por tuberia (`echo "git clean -fd" | bash`): se guarda para el segmento siguiente.
      inner=
      for a in "${T[@]:2}"; do [[ -z $inner && $a == -* ]] || inner+="$a "; done
      # printf: el formato (`%s`) no es texto de la orden pero SI lo son todos los argumentos, sueltos (`printf '%s' "git clean -fd"`) o
      # unidos por el formato (`printf '%s %s' git clean`): cada argumento en su linea, y ademas los argumentos tras el formato juntos.
      if [[ ${T[1]} == printf ]]; then
        inner=
        k=0
        for a in "${T[@]:2}"; do
          if (( ! k )) && [[ $a == -* ]]; then continue; fi
          inner+="$a"$'\n'; k=1
        done
        inner+=${T[*]:3}
      fi
      prev=${inner//\\n/$'\n'} ;;
    sh|bash|zsh|dash|ksh|eval|xargs|find|busybox|flock|watch|taskset|parallel)
      inner=
      if [[ ${T[1]} == eval ]]; then
        inner="${T[*]:2}"
        [[ ${T[2]:-} == -- ]] && inner="${T[*]:3}"
      elif [[ ${T[1]} == busybox ]]; then
        printf -v inner '%q ' "${T[@]:2}"
      elif [[ ${T[1]} == taskset ]]; then
        # La primera palabra que no es opcion es la mascara o la lista de CPU; lo que sigue es la orden.
        for (( i = 2; i < ${#T[@]}; i++ )); do
          case ${T[i]} in -*) ;; *) printf -v inner '%q ' "${T[@]:i+1}"; break ;; esac
        done
      elif [[ ${T[1]} == flock ]]; then
        # `flock [opciones] fichero orden...` o `flock [opciones] fichero -c 'orden'`.
        for (( i = 2; i < ${#T[@]}; i++ )); do
          case ${T[i]} in
            -w|-E|--timeout|--wait|--conflict-exit-code) i=$(( i + 1 )) ;;
            -c|--command) inner=${T[i+1]:-}; break ;;
            -*) ;;
            *) if [[ ${T[i+1]:-} == -c || ${T[i+1]:-} == --command ]]; then inner=${T[i+2]:-}; else printf -v inner '%q ' "${T[@]:i+1}"; fi; break ;;
          esac
        done
      elif [[ ${T[1]} == watch || ${T[1]} == parallel ]]; then
        # Un solo argumento es una cadena de shell (`watch "git clean -fd"`); varios, una orden con sus argumentos. `parallel` acaba en `:::`.
        for (( i = 2; i < ${#T[@]}; i++ )); do
          case ${T[i]} in
            -n|--interval) i=$(( i + 1 )) ;;
            -j|-N|-a|-S|-L|-I|-E|-s|-d|-P|--jobs|--max-args|--arg-file|--sshlogin|--colsep|--delimiter|--results|--joblog|--workdir)
              [[ ${T[1]} == parallel ]] && i=$(( i + 1 )) ;;
            :::*) break ;;
            -*) ;;
            *)
              for (( k = i; k < ${#T[@]}; k++ )); do [[ ${T[k]} == :::* ]] && break; done
              if (( k - i == 1 )); then inner=${T[i]}; else printf -v inner '%q ' "${T[@]:i:k-i}"; fi
              break ;;
          esac
        done
      elif [[ ${T[1]} == xargs ]]; then
        # La orden que recibe xargs es la primera palabra que no es opcion ni valor de una opcion que lo toma aparte.
        for (( i = 2; i < ${#T[@]}; i++ )); do
          case ${T[i]} in
            -I|-n|-P|-L|-s|-d|-E|-a|-J|-R|-S) i=$(( i + 1 )) ;;
            -*) ;;
            *) printf -v inner '%q ' "${T[@]:i}"; break ;;
          esac
        done
      elif [[ ${T[1]} == find ]]; then
        # Cada `-exec`/`-execdir`/`-ok`/`-okdir ... ;|+` es una orden; se juzgan todas.
        k=0
        for (( i = 2; i < ${#T[@]}; i++ )); do
          if (( k )); then
            if [[ ${T[i]} == ';' || ${T[i]} == '+' ]]; then k=0; inner+="; "; else inner+="$(printf '%q ' "${T[i]}")"; fi
          else
            case ${T[i]} in -exec|-execdir|-ok|-okdir) k=1 ;; esac
          fi
        done
      elif shell_prog; then
        inner=$REPLY
      elif shell_stdin; then
        inner=$REPLY
        [[ -n $inner || ( $T_SEP != '|' && $T_SEP != '|&' ) ]] || inner=$pt
      fi
      r2_descend "$depth" "$inner" ;;
    rm)
      dd=0; rm_tree "${T[@]:2}" && tree=1 || tree=0
      for a in "${T[@]:2}"; do
        if (( ! dd )) && [[ $a == -- ]]; then dd=1; continue; fi
        if (( ! dd )) && [[ $a == -* ]]; then continue; fi
        (( tree )) || rm_grave "$a" || continue
        if cmdn_sensitive_operand "$a" && ! cmdn_rm_proof "$a"; then
          log_block "rm on sensitive path"
          echo "BLOCKED: rm on sensitive path (WSL2 risk: NTFS junctions can delete beyond target)." >&2
          echo "Command: $COMMAND" >&2
          echo "Que hacer: borra una ruta concreta del proyecto (rm -rf build dist) o un directorio de build conocido; si de verdad quieres borrar esa ruta, ejecutalo tu con ! en la sesion." >&2
          exit 2
        fi
      done ;;
    git)
      case ${T[2]:-} in
        reset)
          for a in "${T[@]:3}"; do
            [[ $a == -- ]] && break
            # git acepta cualquier prefijo no ambiguo de la opcion: `--h`, `--ha` y `--har` son `--hard`.
            if [[ $a == --h || $a == --ha || $a == --har || $a == --hard ]]; then
              log_block "git reset --hard"
              echo "BLOCKED: git reset --hard discards all uncommitted changes." >&2
              echo "Consider: git stash, or git reset --soft" >&2
              echo "Que hacer: git stash para guardar los cambios o git reset --soft; si quieres descartarlos de verdad, ejecutalo tu con ! en la sesion." >&2
              exit 2
            fi
          done ;;
        clean)
          force=0; dry=0; skip=0
          # `-c clean.requireForce=false` quita el freno: sin `-f` ni `-n` la limpieza ya es real.
          g=${T[0]:-}; g=${g,,}
          [[ $g =~ clean\.requireforce=(false|no|off|0)($|$CMDN_GS) ]] && force=1
          for a in "${T[@]:3}"; do
            if (( skip )); then skip=0; continue; fi
            # En git gana la ultima opcion: `-n --no-dry-run` NO es simulacion. Tambien valen los prefijos
            # no ambiguos (`--no-dry`, `--dry`, `--forc`), que git acepta igual. `-e` toma un valor (el resto de la
            # agrupacion o la palabra siguiente): en `-fen` la `n` es el patron, no una simulacion. Tras `--` solo hay rutas.
            case $a in
              --) break ;;
              --f|--fo|--for|--forc|--force) force=1 ;;
              --d|--dr|--dry|--dry-|--dry-r|--dry-ru|--dry-run) dry=1 ;;
              --no-d|--no-dr|--no-dry|--no-dry-|--no-dry-r|--no-dry-ru|--no-dry-run) dry=0 ;;
              --e|--ex|--exc|--excl|--exclu|--exclud|--exclude) skip=1 ;;
              --*) ;;
              -*)
                for (( k = 1; k < ${#a}; k++ )); do
                  case ${a:k:1} in
                    f|d) force=1 ;;
                    n) dry=1 ;;
                    e) (( k + 1 < ${#a} )) || skip=1; break ;;
                  esac
                done ;;
            esac
          done
          if (( force && ! dry )); then
            log_block "git clean"
            echo "BLOCKED: git clean removes untracked files permanently." >&2
            echo "Run: git clean -n (dry run) first to verify what would be deleted." >&2
            echo "Que hacer: git clean -n (simulacion) para ver que borraria; si quieres borrar de verdad, ejecutalo tu con ! en la sesion." >&2
            exit 2
          fi ;;
        '')  ;;
        *)
          # `git -c alias.x='clean -fd' x`: el subcomando es un alias de la propia linea (`!...` es una orden de shell). Un alias
          # definido antes con `git config alias.x ...` en otra orden no se ve (SECURITY.md).
          [[ ${T[0]:-} == *[aA][lL][iI][aA][sS].* ]] || continue
          IFS=$CMDN_GS read -r -a gopts <<<"${T[0]}"
          for (( i = 0; i < ${#gopts[@]}; i++ )); do
            [[ ${gopts[i]} == -c ]] || continue
            g=${gopts[i+1]:-}
            [[ ${g,,} == "alias.${T[2],,}="* ]] || continue
            g=${g#*=}
            if [[ $g == '!'* ]]; then inner=${g#!}; else inner="git $g"; fi
            printf -v g '%q ' "${T[@]:3}"
            r2_descend "$depth" "$inner $g"
          done ;;
      esac ;;
  esac
done
}
check5 0

exit 0
