@AGENTS.md

## Ceremonia según riesgo
- Cambios sustanciales, ambiguos, irreversibles, de seguridad o producción: `/deep-change`.
  Obtén aprobación del diseño antes de ejecutar; producción requiere confirmación y reversión preparada.
- Consultas y cambios triviales van directos.
- Cambio mínimo por parche; nunca reescribir un fichero entero.
- Verifica con `oraculo -- <cmd>` y muestra el código real de salida.

## Trabajo de campo
Para descubrimiento, cambios de IA, pilotos, Grill Me, gstack, pstack o LLM Wiki, consulta lo pertinente de `~/.claude/templates/ai-fde.md`.

## Interfaces
- UI: `/impeccable` si está instalada; `ui-ux-pro-max` aporta datos, no dirección visual.

## Contexto
- Delega si compensa (`code-explorer`, `quick-checker`). Pide evidencia breve.
- Busca antes de leer, evita relecturas y usa `set -o pipefail` al filtrar.
- Si el proyecto tiene `ESTADO.md` en la raíz y no `nucleo.md`, ese es su estado; no crees `nucleo.md`.
- `.claude/estado/nucleo.md` es el estado: se guarda solo tras cada turno, al compactar y al cerrar (`autosave.sh`, ADR 028; también en un repo sin estado), tras compactar llega inyectado y la historia va a `diario.md`. `handoff --desde` (o `/handoff` con cockpit) fija el foco. Variables: `docs/12-metodologia.md`.
- Fin de fase = parada válida: con el aviso de contexto (persona 60 %, modelo 70 %): `handoff`, informe y propuesta de siguiente foco; después `/clear`. El autocompact es solo el airbag.
- Toda espera de fondo lleva `timeout`: un shell vivo bloquea el handoff automático.
- Cambio de tarea: `/nueva <tarea>` con cockpit (archiva el estado y limpia); sin él, `/clear`.
