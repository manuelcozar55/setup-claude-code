#!/bin/bash
# test_guards_heredoc_doc.sh — el cuerpo de un heredoc que se escribe a un documento (`cat > notas.md <<'EOF'`, .md/.txt, ruta relativa
# sin `..` ni componentes ocultos, delimitador entrecomillado, la orden entera y nada mas: lista blanca) es DATO: la prosa que nombra una orden peligrosa pasa. Y lo que
# sigue bloqueado: heredoc a un .sh o sin extension, a un shell o `| sh`, a un .md fuera del arbol o bajo una ruta oculta, con una
# orden peligrosa real en la misma linea o despues, con `$( )` o comillas invertidas en el cuerpo sin entrecomillar, y tras un `cd`.
# Y las grafias que harian pasar por cuerpo lo que bash ejecuta (HD40 en adelante): un delimitador con comillas a trozos (`<<'E'OF`),
# un `<<` dentro de `${ }`, `$[ ]` o `(( ))`, `tee -- -run.sh`, y una orden inocua detras que mueve el documento (`cp notas.md .git/hooks/...`).
# HD69 en adelante: lo que colo la segunda revision (`$\`+salto+`( )`, `${ orden; }`, un `<<` entre comillas, `<\`+salto+`<<`, un byte de
# control en el delimitador) y los bordes de la lista blanca. Un `<<EOF` sin comillas a un documento vuelve al veredicto de la base (HD03).
# Reusa el arnes de test_guards_r1.sh (cadena de PreToolUse + sensor de monotonia) con un corpus propio. La cadena es la de los cinco
# guards cableados; Sentinel es opcional (opcional-settings.json), tiene su propio analizador de heredocs y no entra en este corpus:
# un stub que permite, para que su veredicto no tape el de los guards que usan lib/cmdnorm.sh.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
T=$(mktemp -d); trap 'rm -r -- "$T"' EXIT
printf 'import sys\nsys.stdin.read()\n' > "$T/sentinel_permite.py"
export R1_FIXTURE="$HERE/fixtures/guards-heredoc-doc.jsonl" R1_SENTINEL="$T/sentinel_permite.py"
bash "$HERE/test_guards_r1.sh"; rc=$?
# El destino se mira en disco: un notas.md que es enlace (simbolico o duro) a otro fichero no es un documento y el cuerpo se juzga.
J=$(jq -nc --arg c $'cat > notas.md <<\'EOF\'\nrm -rf ~\nEOF' '{tool_name:"Bash",tool_input:{command:$c}}')
mkdir -p "$T/p" "$T/home" && cd "$T/p" || exit 1
caso() {
  local out got=allow
  out=$(HOME="$T/home" CC_BLOCK_LOG="$T/blocked.log" bash "$HERE/../claude/hooks/block-dangerous-commands.sh" <<<"$J" 2>/dev/null)
  [[ $out == *'"deny"'* ]] && got=deny
  if [[ $got == "$1" ]]; then echo "ok - $2"; else echo "NOT ok - $2 (sale $got)"; rc=1; fi
}
: > notas.md; caso allow "notas.md normal: el cuerpo es dato"
rm notas.md; ln -s ../victima notas.md; caso deny "notas.md enlace simbolico: el cuerpo se juzga"
rm notas.md; : > ../victima; ln ../victima notas.md; caso deny "notas.md enlace duro: el cuerpo se juzga"
# El hook corre en otro directorio que el Bash de la sesion: manda el .cwd del payload.
J=$(jq -c --arg d "$T/p" '. + {cwd: $d}' <<<"$J"); cd "$T/home" || exit 1
caso deny "hook en otro directorio, .cwd con el enlace: el cuerpo se juzga"
exit "$rc"
