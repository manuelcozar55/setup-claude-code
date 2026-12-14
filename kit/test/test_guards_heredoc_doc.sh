#!/bin/bash
# test_guards_heredoc_doc.sh — el cuerpo de un heredoc que se escribe a un documento (`cat > notas.md <<'EOF'`, .md/.txt, ruta relativa
# sin `..` ni componentes ocultos, primera orden de la linea) es DATO: la prosa que nombra una orden peligrosa pasa. Y lo que
# sigue bloqueado: heredoc a un .sh o sin extension, a un shell o `| sh`, a un .md fuera del arbol o bajo una ruta oculta, con una
# orden peligrosa real en la misma linea o despues, con `$( )` o comillas invertidas en el cuerpo sin entrecomillar, y tras un `cd`.
# Reusa el arnes de test_guards_r1.sh (cadena de PreToolUse + sensor de monotonia) con un corpus propio. La cadena es la de los cinco
# guards cableados; Sentinel es opcional (opcional-settings.json), tiene su propio analizador de heredocs y no entra en este corpus:
# un stub que permite, para que su veredicto no tape el de los guards que usan lib/cmdnorm.sh.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
T=$(mktemp -d); trap 'rm -r -- "$T"' EXIT
printf 'import sys\nsys.stdin.read()\n' > "$T/sentinel_permite.py"
export R1_FIXTURE="$HERE/fixtures/guards-heredoc-doc.jsonl" R1_SENTINEL="$T/sentinel_permite.py"
bash "$HERE/test_guards_r1.sh"
