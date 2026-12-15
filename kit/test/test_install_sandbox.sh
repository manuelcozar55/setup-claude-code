#!/usr/bin/env bash
# test_install_sandbox.sh — pieza opcional `sandbox` (install.sh --con sandbox): anade una clave sandbox estricta a
# settings.json sin pisar una tuya, avisa de lo que corta (git push por SSH, red privada), el plan la ensena sin
# escribir, uninstall --pieza solo retira la del kit y doctor dice si esta activo y que le falta.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; KIT="$HERE/.."; REPO="$KIT/.."
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ck(){ if [ "$1" = "$2" ]; then echo "ok - $3"; pass=$((pass+1)); else echo "NOT ok - $3 ($1 != $2)"; fail=$((fail+1)); fi; }
inst() { local h=$1; shift; env -u ANTHROPIC_BASE_URL HOME="$h" CLAUDE_HOME="$h/.claude" bash "$KIT/install.sh" "$@" > "$h.log" 2>&1; }
unin() { local h=$1; shift; HOME="$h" CLAUDE_HOME="$h/.claude" bash "$REPO/uninstall.sh" "$@" > "$h.unin.log" 2>&1; }
doc() { local h=$1; shift; env -u ANTHROPIC_BASE_URL HOME="$h" CLAUDE_HOME="$h/.claude" XDG_CONFIG_HOME="$h/.config" "$@" bash "$KIT/doctor.sh" 2>&1 || true; }
kit_sb() { jq -S .sandbox "$KIT/sandbox/sandbox.json"; }
sb() { jq -S '.sandbox' "$1/.claude/settings.json"; }

# Forma de la plantilla: lo que Claude Code documenta para la clave sandbox (settings).
ck "$(jq -r '.sandbox | [.enabled, .failIfUnavailable, .allowUnsandboxedCommands, .network.strictAllowlist] | map(tostring) | join(",")' "$KIT/sandbox/sandbox.json")" "true,true,false,true" "plantilla: estricta (enabled, failIfUnavailable, sin escapes, red cerrada)"
ck "$(jq -r '.sandbox.credentials.files | length > 0 and all((.path | type) == "string" and (.mode | IN("deny","mask")))' "$KIT/sandbox/sandbox.json")" "true" "plantilla: credentials.files son {path, mode}"
ck "$(jq -r '.sandbox.credentials.envVars | length > 0 and all((.name | type) == "string" and (.mode | IN("deny","mask")))' "$KIT/sandbox/sandbox.json")" "true" "plantilla: credentials.envVars son {name, mode}"
ck "$(grep -c "$HOME" "$KIT/sandbox/sandbox.json")" "0" "plantilla: sin rutas del home de nadie"

# Sin --con no hay sandbox.
H="$tmp/sin"; mkdir -p "$H"; inst "$H" --apply
ck "$(jq 'has("sandbox")' "$H/.claude/settings.json")" "false" "sin --con sandbox, settings.json no lleva la clave"
ck "$(grep -c "opcional, no instalado:.* sandbox" "$H.log")" "1" "y el instalador dice como pedirla"

# --con sandbox sobre un settings.json sin clave: se anade la del kit y se avisa de lo que corta.
H="$tmp/con"; mkdir -p "$H"; inst "$H" --apply --con sandbox
ck "$(sb "$H")" "$(kit_sb)" "--con sandbox: settings.json lleva la clave del kit"
ck "$([ -f "$H/.claude/scc/sandbox/sandbox.json" ] && echo y)" "y" "y deja la plantilla en scc/sandbox/"
ck "$(grep -c 'sandbox: clave estricta del kit.*git push por SSH y la red privada' "$H.log")" "1" "el aviso de git push por SSH y red privada sale al instalar"
ck "$(grep -c 'bubblewrap y socat (el kit no los instala)' "$H.log")" "1" "y que bubblewrap y socat no los instala el kit"
c1="$(sb "$H")"; inst "$H" --apply
ck "$(sb "$H")" "$c1" "actualizar sin --con la conserva igual (idempotente)"
ck "$(grep -c "conservado (ya estaba instalado): sandbox" "$H.log")" "1" "y lo dice, con la orden para quitarla"

# Una clave sandbox propia, distinta, no se pisa en silencio.
H="$tmp/propia"; mkdir -p "$H/.claude"
echo '{"sandbox":{"enabled":false,"network":{"allowedDomains":["interno.example"]}},"model":"mio"}' > "$H/.claude/settings.json"
propia="$(jq -S .sandbox "$H/.claude/settings.json")"
inst "$H" --apply --con sandbox
ck "$(sb "$H")" "$propia" "una clave sandbox propia no se sustituye ni se fusiona"
ck "$(jq -r .model "$H/.claude/settings.json")" "mio" "y el resto de lo tuyo sigue"
ck "$(grep -c 'clave sandbox distinta de la del kit: se conserva la tuya' "$H.log")" "1" "y el instalador lo dice, no lo calla"
unin "$H" --kit --pieza sandbox --apply
ck "$(sb "$H")" "$propia" "uninstall --pieza sandbox no retira una clave que no es la del kit"

# Una propia IGUAL a la del kit se trata como la del kit (se avisa del corte, no hay nada que pisar).
H="$tmp/igual"; mkdir -p "$H/.claude"
jq '{sandbox: .sandbox}' "$KIT/sandbox/sandbox.json" > "$H/.claude/settings.json"
inst "$H" --apply --con sandbox
ck "$(sb "$H")" "$(kit_sb)" "una clave igual a la del kit queda como estaba"

# --plan: ensena lo que haria y el aviso, sin escribir en CLAUDE_HOME.
H="$tmp/plan"; mkdir -p "$H/.claude"; echo '{"model":"mio"}' > "$H/.claude/settings.json"
antes="$(cat "$H/.claude/settings.json")"
inst "$H" --plan --con sandbox
ck "$(cat "$H/.claude/settings.json")" "$antes" "--plan --con sandbox no toca settings.json"
ck "$(grep -c '+ sandbox: ' "$H.log")" "1" "el plan lista la clave sandbox como anadida"
ck "$(grep -c 'git push por SSH y la red privada' "$H.log")" "1" "el plan lleva el aviso de git push por SSH y red privada"

# uninstall --pieza sandbox retira la del kit y deja lo demas.
H="$tmp/con"; unin "$H" --kit --pieza sandbox --apply
ck "$(jq 'has("sandbox")' "$H/.claude/settings.json")" "false" "uninstall --pieza sandbox retira la clave del kit"
ck "$([ -e "$H/.claude/scc/sandbox/sandbox.json" ] && echo y || echo n)" "n" "y su plantilla"
ck "$([ -x "$H/.claude/hooks/branch-guard.sh" ] && echo y)" "y" "y el nucleo sigue"

# doctor: bwrap y socat presentes (falsos en un PATH propio) y ausentes (granja sin ellos).
H="$tmp/doc"; mkdir -p "$H"; inst "$H" --apply --con sandbox
ok_bin="$tmp/okbin"; mkdir -p "$ok_bin"; printf '#!/bin/sh\nexit 0\n' > "$ok_bin/bwrap"; cp "$ok_bin/bwrap" "$ok_bin/socat"; chmod +x "$ok_bin/bwrap" "$ok_bin/socat"
out="$(doc "$H" env "PATH=$ok_bin:$PATH")"
ck "$(grep -c '^PASS · sandbox activo, con bwrap y socat' <<<"$out")" "1" "doctor: sandbox activo con dependencias -> PASS"
farm="$tmp/sinbwrap"; mkdir -p "$farm"
IFS=: read -ra dirs <<< "$PATH"
for d in "${dirs[@]}"; do
  [ -d "$d" ] || continue
  for f in "$d"/*; do
    b="${f##*/}"
    [ -e "$f" ] && [ "$b" != bwrap ] && [ "$b" != socat ] && [ ! -e "$farm/$b" ] && ln -s "$f" "$farm/$b"
  done
done
ck "$(PATH="$farm" bash -c 'command -v bwrap >/dev/null 2>&1 || command -v socat >/dev/null 2>&1; echo $?')" "1" "la granja no tiene bwrap ni socat (falsabilidad del caso)"
out="$(doc "$H" env "PATH=$farm")"
ck "$(grep -c '^WARN · sandbox activo pero faltan dependencias de sistema: bwrap socat' <<<"$out")" "1" "doctor: sin bwrap ni socat -> WARN que los nombra"
ck "$(grep -c '^PASS · sandbox activo' <<<"$out")" "0" "y no da PASS"
# Sin failIfUnavailable el sandbox puede desaparecer en silencio.
jq 'del(.sandbox.failIfUnavailable)' "$H/.claude/settings.json" > "$H/s.json" && cp "$H/s.json" "$H/.claude/settings.json"
out="$(doc "$H" env "PATH=$ok_bin:$PATH")"
ck "$(grep -c '^WARN · sandbox activo sin failIfUnavailable' <<<"$out")" "1" "doctor: sin failIfUnavailable -> WARN"
# Pieza instalada pero clave desactivada, y sin pieza ni clave: silencio.
jq '.sandbox.enabled = false' "$H/.claude/settings.json" > "$H/s.json" && cp "$H/s.json" "$H/.claude/settings.json"
out="$(doc "$H" env "PATH=$ok_bin:$PATH")"
ck "$(grep -c '^WARN · la pieza sandbox esta instalada pero' <<<"$out")" "1" "doctor: pieza instalada y sandbox desactivado -> WARN"
H="$tmp/sin"; out="$(doc "$H" env "PATH=$ok_bin:$PATH")"
ck "$(grep -ci 'sandbox' <<<"$out" | tr -d ' ')" "1" "doctor: sin pieza ni clave solo consta como opcional no instalada"

echo "== $pass ok, $fail fallos =="
[ "$fail" -eq 0 ]
