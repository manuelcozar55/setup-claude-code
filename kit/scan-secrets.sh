#!/usr/bin/env bash
# scan-secrets.sh — Gate determinista de secretos/PII sobre el kit.
# Uso: scan-secrets.sh [DIR]   (default: carpeta del propio script)
# Exit 0 = limpio (PASS); 1 = hallazgos (FAIL).
set -euo pipefail
# Los rangos como [a-z] dependen del locale: con en_US.UTF-8 casan «ñ» y con C.UTF-8 no. El
# mismo kit daba FAIL en el doctor de Debian y PASS en CI. Un gate determinista no depende de eso.
export LC_ALL=C
TARGET="${1:-$(cd "$(dirname "$0")" && pwd)}"
SELF="$(basename "$0")"

# Patrones de VALOR (no de nombre). Los nombres de variables (ANTHROPIC_API_KEY) son válidos.
PATTERNS=(
  '\<sk-[A-Za-z0-9_-]{20,}'
  'pplx-[A-Za-z0-9]{20,}'
  'gh[oprsu]_[A-Za-z0-9]{20,}'
  'AKIA[0-9A-Z]{16}'
  'xox[baprs]-[A-Za-z0-9-]{10,}'
  '-----BEGIN [A-Z ]*PRIVATE KEY'
  '/root/'
)
EMAIL_RE='[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
HOME_RE='/home/[a-z][a-z0-9._-]*/'
found=0
report() { echo "LEAK: $1"; found=1; }

# Dentro de un repo git NO se escanea lo ignorado. Un fichero ignorado no se va a
# commitear, asi que un hallazgo ahi es ruido -- y era ruido con consecuencias:
# test_harness_structure.sh ejecuta este escaner sobre la raiz del repo, y daba ROJO en
# la maquina de quien tuviera scratch de SDD en disco y VERDE en CI, donde el clon esta
# limpio. Un sensor cuyo resultado depende de ficheros que no viajan no mide el repo.
# Fuera de un repo (los fixtures de test) se enumera con find, como antes.
list_files() {
  if git -C "$TARGET" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -C "$TARGET" ls-files -z --cached --others --exclude-standard \
      | while IFS= read -r -d '' rel; do printf '%s\0' "$TARGET/$rel"; done
  else
    find "$TARGET" -type f -not -path '*/.git/*' -print0
  fi
}

# Prefiltro: un solo grep con TODOS los patrones del bucle descarta los ficheros que no casan con ninguno; el
# detalle de cada candidato y su salida no cambian. Por fichero eran ~11 procesos (4 s sobre el kit), y doctor.sh
# lo corre en cada install.sh: medio make test se iba aqui. Un patrón nuevo del bucle tiene que entrar aquí también.
candidatos() {
  local args=() p
  for p in "${PATTERNS[@]}" "$EMAIL_RE" "$HOME_RE"; do args+=(-e "$p"); done
  list_files | xargs -0 -r grep -lIsE --null "${args[@]}" -- || true
}

while IFS= read -r -d '' f; do
  [ -f "$f" ] || continue
  base="$(basename "$f")"
  # El propio escáner y su test documentan patrones: se excluyen.
  [ "$base" = "$SELF" ] && continue
  [ "$base" = "test_scan_secrets.sh" ] && continue
  for p in "${PATTERNS[@]}"; do
    if grep -InE -e "$p" "$f" >/dev/null 2>&1; then
      report "patrón /$p/ en $f"; grep -InE -e "$p" "$f" | head -2 || true
    fi
  done
  # Emails que no sean de ejemplo/noreply = PII.
  if grep -InoE "$EMAIL_RE" "$f" 2>/dev/null \
       | grep -viE '@example\.(com|org)|noreply@|you@example|manuelcozar55@gmail\.com' >/dev/null 2>&1; then
    report "email real en $f"
    grep -InoE "$EMAIL_RE" "$f" \
      | grep -viE '@example\.(com|org)|noreply@|you@example|manuelcozar55@gmail\.com' | head -2 || true
  fi
  # Ruta del home de una persona concreta. No entra en PATTERNS porque necesita excluir
  # los marcadores de posicion legitimos, igual que el check de emails. Por que existe:
  # este kit vendoriza sentinel, y la copia de origen habia sustituido /root/ por el home
  # literal de un usuario al cambiar de maquina -- incluida la PLANTILLA de allowlist, que
  # es el peor sitio posible. Que no llegara al repo publico fue disciplina, no sensor.
  if grep -InoE "$HOME_RE" "$f" 2>/dev/null \
       | grep -viE '/home/(ciuser|user|usuario|youruser|tu-usuario|tuusuario)/' >/dev/null 2>&1; then
    report "ruta del home de un usuario concreto en $f (usa \$HOME o ~)"
    grep -InoE "$HOME_RE" "$f" \
      | grep -viE '/home/(ciuser|user|usuario|youruser|tu-usuario|tuusuario)/' | head -2 || true
  fi
done < <(candidatos)

if [ "$found" -ne 0 ]; then echo "FAIL: secretos/PII detectados en $TARGET"; exit 1; fi
echo "PASS: sin secretos/PII en $TARGET"
