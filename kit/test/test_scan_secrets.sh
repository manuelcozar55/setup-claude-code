#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCAN="$HERE/../scan-secrets.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if [ "$1" = "$2" ]; then echo "ok - $3"; pass=$((pass+1)); else echo "NOT ok - $3 (got $1 want $2)"; fail=$((fail+1)); fi; }

# Caso limpio -> PASS (exit 0)
mkdir -p "$tmp/clean"
# shellcheck disable=SC2016 # '$HOME' literal a proposito: el fixture prueba
# que un "$HOME" sin expandir en texto no dispara el scanner de secretos.
printf 'ANTHROPIC_API_KEY=your-key-here\nhome=%s/.claude\nmail: you@example.com\n' '$HOME' > "$tmp/clean/ok.txt"
set +e; bash "$SCAN" "$tmp/clean" >/dev/null 2>&1; rc=$?; set -e
check "$rc" "0" "kit limpio pasa"

# Caso con clave -> FAIL (exit 1)
mkdir -p "$tmp/dirty"
printf 'key=sk-ant-api03-%s\n' "$(printf 'A%.0s' {1..40})" > "$tmp/dirty/leak.txt"
set +e; bash "$SCAN" "$tmp/dirty" >/dev/null 2>&1; rc=$?; set -e
check "$rc" "1" "clave sk- detectada"

# Caso con ruta /root/ -> FAIL
mkdir -p "$tmp/root"; printf 'path=/root/.claude/x\n' > "$tmp/root/leak.txt"
set +e; bash "$SCAN" "$tmp/root" >/dev/null 2>&1; rc=$?; set -e
check "$rc" "1" "ruta /root detectada"

# Caso con clave privada -> FAIL. El patron empieza por guiones: sin -e, grep lo tomaba por una opcion y no detectaba nada.
mkdir -p "$tmp/pkey"; printf -- '-----BEGIN %s PRIVATE KEY-----\n' RSA > "$tmp/pkey/id.txt"
set +e; bash "$SCAN" "$tmp/pkey" >/dev/null 2>&1; rc=$?; set -e
check "$rc" "1" "clave privada detectada"

# Caso con email real (no example) -> FAIL
mkdir -p "$tmp/mail"; printf 'contact real.person@company.io\n' > "$tmp/mail/leak.txt"
set +e; bash "$SCAN" "$tmp/mail" >/dev/null 2>&1; rc=$?; set -e
check "$rc" "1" "email real detectado"

# Caso prosa kebab-case (no debe falso-positivar) -> PASS
mkdir -p "$tmp/kebab"; printf 'Proceso risk-mitigation-and-compliance-review y task-driven-development-workflow.\n' > "$tmp/kebab/ok.txt"
set +e; bash "$SCAN" "$tmp/kebab" >/dev/null 2>&1; rc=$?; set -e
check "$rc" "0" "prosa kebab-case no falso-positiva"

# Caso con la ruta del home de una persona concreta -> FAIL
# El defecto real que lo motiva: la copia de origen de sentinel habia sustituido /root/
# por el home literal de un usuario al cambiar de maquina, plantilla de allowlist incluida.
mkdir -p "$tmp/homedir"; printf 'allow: /home/juanperez/.claude/hooks/\n' > "$tmp/homedir/leak.txt"
set +e; bash "$SCAN" "$tmp/homedir" >/dev/null 2>&1; rc=$?; set -e
check "$rc" "1" "ruta del home de un usuario concreto detectada"

# Y los marcadores de posicion NO deben falso-positivar (ciuser lo usan los fixtures de CI)
mkdir -p "$tmp/homeph"; printf 'ej: /home/ciuser/x y /home/usuario/y y /home/*/z\n' > "$tmp/homeph/ok.txt"
set +e; bash "$SCAN" "$tmp/homeph" >/dev/null 2>&1; rc=$?; set -e
check "$rc" "0" "marcadores de posicion de home no falso-positivan"

# Y el resultado no depende del locale: con en_US.UTF-8, [a-z] casaba «ñ», y el fixture /home/ñandú/
# de test_nucleo_lib.sh daba FAIL en el doctor de Debian y PASS en CI (C.UTF-8). Sin un locale asi
# instalado el caso no discrimina, y su nombre lo dice.
loc="$(locale -a 2>/dev/null | grep -iE '^(en_US|es_ES)\.utf-?8$' | head -n 1 || true)"
mkdir -p "$tmp/homeutf8"; printf 'raiz: /home/ñandú/proyecto\n' > "$tmp/homeutf8/ok.txt"
set +e; LC_ALL="${loc:-C.UTF-8}" bash "$SCAN" "$tmp/homeutf8" >/dev/null 2>&1; rc=$?; set -e
check "$rc" "0" "el home no ASCII no depende del locale (${loc:-sin locale que lo discrimine})"

# Dentro de un repo git, lo IGNORADO no se escanea; lo trackeado si.
# Por que se prueba: test_harness_structure.sh corre este escaner sobre la raiz, y antes
# daba rojo en la maquina de quien tuviera scratch en disco y verde en CI (clon limpio).
if command -v git >/dev/null 2>&1; then
  mkdir -p "$tmp/repo"
  git -C "$tmp/repo" init -q 2>/dev/null
  printf 'scratch/\n' > "$tmp/repo/.gitignore"
  mkdir -p "$tmp/repo/scratch"
  printf 'path=/root/.claude/x\n' > "$tmp/repo/scratch/ignorado.txt"
  set +e; bash "$SCAN" "$tmp/repo" >/dev/null 2>&1; rc=$?; set -e
  check "$rc" "0" "un fichero IGNORADO con un hallazgo no ensucia el resultado"
  printf 'path=/root/.claude/x\n' > "$tmp/repo/trackeado.txt"
  git -C "$tmp/repo" add trackeado.txt 2>/dev/null
  set +e; bash "$SCAN" "$tmp/repo" >/dev/null 2>&1; rc=$?; set -e
  check "$rc" "1" "el mismo hallazgo en un fichero TRACKEADO si falla (la exclusion no es un agujero)"
else
  echo "skip - git ausente: no se prueba la enumeracion consciente de git"
  [ -z "${SCC_SKIP_LOG:-}" ] || echo "SKIP: enumeracion consciente de git (test_scan_secrets.sh): git ausente" >> "$SCC_SKIP_LOG"
fi

echo "== $pass passed, $fail failed =="
[ "$fail" -eq 0 ]
