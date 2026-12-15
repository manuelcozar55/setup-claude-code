#!/usr/bin/env bash
# QUE-HACE: guarda sin modelo la sección «Último turno (auto)» de nucleo.md al terminar el turno, tras compactar y al cerrar la sesión; no escribe nada en la conversación.
# Stop | PostCompact | SessionEnd — guardado sin modelo (ADR 028, capa 1): `handoff --auto` deja en nucleo.md la sección
# «Último turno (auto)» (ver bin/handoff). Un script para los tres eventos: el stdin trae hook_event_name, session_id,
# transcript_path y cwd, y el CLI decide el resto.
# PostCompact además mide las anclas del checkpoint (nucleo_compact_medir): solo log, sin systemMessage.
# Stop va con async:true y timeout 10, PostCompact con 8 y SessionEnd con 10 (settings.json): el timeout declarado manda; sin él
# SessionEnd se cancela a 1,5 s (medido en 2.1.311) y no escribe. El CLI se acota a 5 s por dentro.
# Solo el hilo principal (agent_id vacío). Nunca escribe en stdout (no inyecta contexto) y sale 0 siempre.
set -u
IN=$(cat)
AGENTE=$(jq -r '.agent_id // empty' <<<"$IN" 2>/dev/null) || AGENTE=""
[ -z "$AGENTE" ] || exit 0
# shellcheck source=SCRIPTDIR/lib/nucleo.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/nucleo.sh"
[ "$(jq -r '.hook_event_name // empty' <<<"$IN" 2>/dev/null)" != PostCompact ] || nucleo_compact_medir "$IN" || true
# `timeout` es el padre de handoff: sin esto la ranura de ~ (por pid de claude) no se encontraría.
P=$(nucleo_sesion_pid 2>/dev/null) && export CLAUDE_PID=$P
HO=$(dirname "${BASH_SOURCE[0]}")/../bin/handoff
[ -x "$HO" ] || HO=$HOME/.claude/bin/handoff
[ -x "$HO" ] || exit 0
printf '%s' "$IN" | timeout 5 "$HO" --auto --json >/dev/null 2>&1 || {
  RC=$?
  # handoff anota en autosave.log cada turno, guardado u omitido; si muere (timeout, set -e) no anota nada: lo anota el hook.
  SID=$(jq -r '.session_id // empty' <<<"$IN" 2>/dev/null); case $SID in '' | *[!A-Za-z0-9_-]*) SID=- ;; esac
  case $(jq -r '.hook_event_name // empty' <<<"$IN" 2>/dev/null) in PostCompact) MO=compact ;; SessionEnd) MO=fin ;; *) MO=stop ;; esac
  M="rc $RC"; [ "$RC" != 124 ] || M="rc 124: timeout de 5 s"
  L=${CLAUDE_HOME:-$HOME/.claude}/session-logs
  mkdir -p "$L" 2>/dev/null && printf '%s\t%s\t%s\t0\t0\tfallo=%s\n' "$(date -u +%FT%TZ)" "$SID" "$MO" "$M" >>"$L/autosave.log" 2>/dev/null
}
exit 0
