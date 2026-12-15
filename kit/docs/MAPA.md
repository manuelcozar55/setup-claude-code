# Mapa del kit

> Generado por `scripts/generar-mapa.sh` desde `kit/claude/settings.json` y el código. No lo edites a mano:
> cambia el código (o `scripts/mapa-interruptores.tsv`) y regenera. `kit/test/test_mapa.sh` falla si no coincide.

## Hooks cableados

Cada fila es una entrada de `settings.json` de la instalación por defecto. Todos terminan sin bloquear salvo los guards, que bloquean con un mensaje que dice qué hacer.
Lo que se cablea solo al pedirlo con `install.sh --con <pieza>` (Sentinel, avisos de contexto, cockpit, `esenciales`) no sale en la tabla.
Para quitar un hook, bórralo de `~/.claude/settings.json` y anota el script en `~/.claude/.kit-desactivados` (ver `OPERAR.md`).

| Evento | Matcher | Script | Qué hace | Variables que lee | Cómo se apaga |
|---|---|---|---|---|---|
| PreToolUse | `Bash` | `block-dangerous-commands.sh` | Deniega pipe-a-shell, rm -rf sin prueba de inocuidad, force push y --no-verify, -c core.hooksPath y exfiltracion de credenciales; pregunta ante un lease a una rama de trabajo, un rm -rf de un build, --tags o git config de hooks; deja pasar el texto que solo es dato (echo, mensaje de commit, patron de grep) en una linea de una sola orden. | `CC_GUARD_LOG`, `CC_SAFE_DELETE_DIRS` | solo quitándolo de `settings.json` |
| PreToolUse | `Bash` | `branch-guard.sh` | Deniega git push a las ramas protegidas (main, master, production; CC_PROTECT_BRANCHES) aunque vaya con refspec, HEAD, +rama o dentro de bash -c; falla cerrado si no puede analizar la orden; deja pasar los push a ramas de trabajo y todo lo que no sea git push. | `CC_GUARD_LOG`, `CC_PROTECT_BRANCHES`, `CC_SAFE_DELETE_DIRS` | `CC_PROTECT_BRANCHES`: cambia las ramas protegidas (por defecto `main:master:production`) |
| PreToolUse | `Bash` | `destructive-guard.sh` | Deniega rm -rf de rutas sensibles (home, /, .., comodines, enlaces), find -delete amplio, git reset --hard y git clean; deja pasar rm -rf de un directorio de build probado (CC_SAFE_DELETE_DIRS) y el texto que solo menciona esos comandos; CC_ALLOW_DESTRUCTIVE=1 lo apaga. | `CC_ALLOW_DESTRUCTIVE`, `CC_BLOCK_LOG`, `CC_GUARD_LOG`, `CC_SAFE_DELETE_DIRS` | `CC_ALLOW_DESTRUCTIVE`: `CC_ALLOW_DESTRUCTIVE=1` en el entorno de la sesión apaga el guard entero (no vale como prefijo de una orden); `CC_BLOCK_LOG`: cambia el fichero donde anota lo que bloquea (por defecto `audit-logs/blocked-commands.log`); `CC_SAFE_DELETE_DIRS`: amplía los directorios que se pueden borrar sin avisar |
| PreToolUse | `Bash` | `secret-guard.sh` | Deniega leer por Bash (cat, base64, cp, tar, scp, openssl, curl -F f=@) las claves de ~/.ssh, ~/.aws/credentials, .env, ~/.netrc, ~/.pgpass, ~/.npmrc, ~/.kube/config, ~/.docker/config.json, ~/.git-credentials y ~/.gnupg; deniega git add de .env,credenciales y claves privadas (por nombre, patron o comodin) y git add -A/. con un .env sin ignorar; deja pasar el resto de git add; el contenido de lo que se commitea lo mira el pre-commit con gitleaks (Capa 2). | `CC_GUARD_LOG`, `CC_SAFE_DELETE_DIRS` | solo quitándolo de `settings.json` |
| PreToolUse | `Bash` | `bash-write-guard.sh` | Deniega una orden que ESCRIBE un secreto (clave privada, token, clave de API) con cat > f <<EOF, echo >>, tee o sed -i; deja pasar las que no escriben (no hay > ni << ni tee ni sed) y el texto sin patron de secreto. | `CC_GUARD_LOG` | solo quitándolo de `settings.json` |
| PreToolUse | `Read` | `stale-read-guard.py` | avisa, sin bloquear, cuando se va a releer un fichero que esta misma sesión ya editó. | `CC_WARN_DIR`, `PYTHON_HOOK_BIN` | `CC_WARN_DIR`: cambia dónde anota los avisos; `PYTHON_HOOK_BIN`: elige el intérprete de Python |
| PreToolUse | `Write\|Edit\|MultiEdit\|NotebookEdit` | `write-guard.py` | escanea lo que Write, Edit, MultiEdit y NotebookEdit van a escribir en busca de secretos: avisa y bloquea los de alta confianza. | `CC_WARN_DIR`, `PYTHON_HOOK_BIN` | `CC_WARN_DIR`: cambia dónde anota los avisos; `PYTHON_HOOK_BIN`: elige el intérprete de Python |
| SessionStart | — | `session-start.sh` | al empezar la sesión imprime una línea de señal de vida con las entradas de memoria del proyecto y avisa si el índice MEMORY.md pasa de 60 líneas. | — | solo quitándolo de `settings.json` |
| SessionStart | `startup\|clear\|resume\|compact` | `session-start-estado.sh` | al arrancar, limpiar, reanudar o compactar inyecta nucleo.md como dato para retomar el trabajo (tras compactar, por secciones y con el checkpoint de pre-compact.sh), y avisa si la caché caducó o si otra sesión es dueña del estado. | `CLAUDE_HOME`, `NUCLEO_COCKPIT`, `NUCLEO_DUENO_TTL`, `NUCLEO_GATE`, `NUCLEO_REGISTRO`, `NUCLEO_TOPE`, `NUCLEO_VINCULO` | `NUCLEO_TOPE`: bytes de `nucleo.md` que se inyectan (por defecto 6500, menos la reserva del bloque de agentes); `NUCLEO_REGISTRO`: fichero con las raíces de proyecto que alimentan el índice de tareas de `~`; `NUCLEO_DUENO_TTL`: segundos tras los que caduca un dueño de estado sin identidad de proceso (por defecto 14400); `NUCLEO_VINCULO`: `0`: ignora el proyecto al que una sesión lanzada en `~` se vinculó |
| PreCompact | `manual\|auto` | `pre-compact.sh` | deja un checkpoint determinista en .claude/estado/checkpoints/ antes de compactar y anota si nucleo.md llegaba fresco a la compactación. | `CLAUDE_HOME`, `NUCLEO_CHECKPOINT_KEEP`, `NUCLEO_COCKPIT`, `NUCLEO_DUENO_TTL`, `NUCLEO_GATE`, `NUCLEO_REGISTRO`, `NUCLEO_TOPE`, `NUCLEO_VINCULO` | `NUCLEO_CHECKPOINT_KEEP`: cuántos checkpoints se conservan por proyecto |
| PostCompact | — | `autosave.sh` | guarda sin modelo la sección «Último turno (auto)» de nucleo.md al terminar el turno, tras compactar y al cerrar la sesión; no escribe nada en la conversación. | `CLAUDE_HOME`, `NUCLEO_COCKPIT`, `NUCLEO_DUENO_TTL`, `NUCLEO_GATE`, `NUCLEO_REGISTRO`, `NUCLEO_TOPE`, `NUCLEO_VINCULO` | solo quitándolo de `settings.json` |
| Stop | — | `agentes.sh` | registra cada subagente (inicio, fin e informe) en .claude/estado/agentes.jsonl y, en el Stop, con NUCLEO_GATE=observe\|block, anota si hubo un commit sin actualizar nucleo.md (solo bloquea con =block). | `CLAUDE_HOME`, `NUCLEO_COCKPIT`, `NUCLEO_DUENO_TTL`, `NUCLEO_GATE`, `NUCLEO_REGISTRO`, `NUCLEO_TOPE`, `NUCLEO_VINCULO` | `NUCLEO_GATE`: apagada por defecto; `observe` anota un commit sin `nucleo.md` tocado, `block` bloquea el `Stop` en ese caso |
| Stop | — | `autosave.sh` | guarda sin modelo la sección «Último turno (auto)» de nucleo.md al terminar el turno, tras compactar y al cerrar la sesión; no escribe nada en la conversación. | `CLAUDE_HOME`, `NUCLEO_COCKPIT`, `NUCLEO_DUENO_TTL`, `NUCLEO_GATE`, `NUCLEO_REGISTRO`, `NUCLEO_TOPE`, `NUCLEO_VINCULO` | solo quitándolo de `settings.json` |
| SubagentStart | — | `agentes.sh` | registra cada subagente (inicio, fin e informe) en .claude/estado/agentes.jsonl y, en el Stop, con NUCLEO_GATE=observe\|block, anota si hubo un commit sin actualizar nucleo.md (solo bloquea con =block). | `CLAUDE_HOME`, `NUCLEO_COCKPIT`, `NUCLEO_DUENO_TTL`, `NUCLEO_GATE`, `NUCLEO_REGISTRO`, `NUCLEO_TOPE`, `NUCLEO_VINCULO` | `NUCLEO_GATE`: apagada por defecto; `observe` anota un commit sin `nucleo.md` tocado, `block` bloquea el `Stop` en ese caso |
| SubagentStop | — | `agentes.sh` | registra cada subagente (inicio, fin e informe) en .claude/estado/agentes.jsonl y, en el Stop, con NUCLEO_GATE=observe\|block, anota si hubo un commit sin actualizar nucleo.md (solo bloquea con =block). | `CLAUDE_HOME`, `NUCLEO_COCKPIT`, `NUCLEO_DUENO_TTL`, `NUCLEO_GATE`, `NUCLEO_REGISTRO`, `NUCLEO_TOPE`, `NUCLEO_VINCULO` | `NUCLEO_GATE`: apagada por defecto; `observe` anota un commit sin `nucleo.md` tocado, `block` bloquea el `Stop` en ese caso |
| SessionEnd | — | `agentes.sh` | registra cada subagente (inicio, fin e informe) en .claude/estado/agentes.jsonl y, en el Stop, con NUCLEO_GATE=observe\|block, anota si hubo un commit sin actualizar nucleo.md (solo bloquea con =block). | `CLAUDE_HOME`, `NUCLEO_COCKPIT`, `NUCLEO_DUENO_TTL`, `NUCLEO_GATE`, `NUCLEO_REGISTRO`, `NUCLEO_TOPE`, `NUCLEO_VINCULO` | `NUCLEO_GATE`: apagada por defecto; `observe` anota un commit sin `nucleo.md` tocado, `block` bloquea el `Stop` en ese caso |
| SessionEnd | — | `autosave.sh` | guarda sin modelo la sección «Último turno (auto)» de nucleo.md al terminar el turno, tras compactar y al cerrar la sesión; no escribe nada en la conversación. | `CLAUDE_HOME`, `NUCLEO_COCKPIT`, `NUCLEO_DUENO_TTL`, `NUCLEO_GATE`, `NUCLEO_REGISTRO`, `NUCLEO_TOPE`, `NUCLEO_VINCULO` | solo quitándolo de `settings.json` |

## Variables de entorno

Todas las que leen los hooks, las órdenes de `bin/` y Sentinel con un valor por defecto, y quién las lee.

| Variable | La leen |
|---|---|
| `CC_ALLOW_DESTRUCTIVE` | `destructive-guard.sh` |
| `CC_BLOCK_LOG` | `destructive-guard.sh` |
| `CC_GUARD_LOG` | `efectividad`, `guardlog.sh`, `sentinel_preflight.py` |
| `CC_PROTECT_BRANCHES` | `branch-guard.sh` |
| `CC_SAFE_DELETE_DIRS` | `cmdnorm.sh` |
| `CC_WARN_DIR` | `optional-hook.sh` |
| `CLAUDE_HOME` | `agentes.sh`, `autosave.sh`, `efectividad`, `handoff`, `nucleo-nudge.sh`, `nucleo.sh`, `pre-compact.sh`, `session-start-estado.sh` |
| `COCKPIT_AUTO_HANDOFF` | `nucleo-nudge.sh` |
| `CUPO_UMBRAL` | `cupo` |
| `NUCLEO_AUTOINICIO` | `handoff` |
| `NUCLEO_CHECKPOINT_KEEP` | `pre-compact.sh` |
| `NUCLEO_COCKPIT` | `nucleo.sh` |
| `NUCLEO_DUENO_TTL` | `nucleo.sh` |
| `NUCLEO_FUSION_PAUSA` | `handoff` |
| `NUCLEO_GATE` | `nucleo.sh` |
| `NUCLEO_REGISTRO` | `nucleo.sh` |
| `NUCLEO_TOPE` | `nucleo.sh` |
| `NUCLEO_VINCULO` | `nucleo.sh` |
| `PYTHON_HOOK_BIN` | `optional-hook.sh` |

## Agentes

| Agente | Para qué |
|---|---|
| `code-explorer` | Deeply analyzes one existing codebase feature by tracing execution paths, mapping architecture layers, and documenting dependencies. |
| `code-reviewer` | Expert code review specialist. |
| `deep-worker` | Use for autonomous end-to-end implementation when scope is already clear. |
| `pr-test-analyzer` | Reviews whether the tests in a pull request or diff cover the new behavior and its edge cases. |
| `quick-checker` | Fast, cheap verification for routine checks. |
| `security-reviewer` | Security vulnerability detection specialist. |
| `silent-failure-hunter` | Audits a diff for silent failures: swallowed exceptions, broad catch blocks, fallbacks that mask errors, and shell commands that hide failures. |

## Skills

| Skill | Para qué |
|---|---|
| `deep-change` | Plan, execute and verify substantial code or configuration changes with an approved plan in nucleo.md, evidence-backed commits and isolated validation. |
| `retro` | Conduct a retrospective on a coding session. |
| `verification-before-completion` | Use before saying work is done, fixed or passing, and before committing or opening a PR: run the command that proves the claim and read its real exit code and output first. |

## Órdenes de `~/.claude/bin`

| Orden | Qué hace |
|---|---|
| `cupo` | comprobación previa a una sesión autónoma larga: ¿queda cupo de suscripción? Válido donde haya `claude`. |
| `efectividad` | cifras de uso real de scc leídas de los transcripts, del log de frescura de nucleo.md y del registro de decisiones de los guards. |
| `handoff` | el estado de un proyecto (.claude/estado/nucleo.md) entre sesiones. |
| `oraculo` | ejecuta una verificación y dice la verdad sobre su rc. |
| `scc` | lanza Claude Code con el cockpit y los plugins del kit cargados desde la copia que install.sh deja en $CLAUDE_HOME/scc/ (no depende de donde este el clon). |

## Órdenes del cockpit (mod opcional)

| Orden | Qué hace |
|---|---|
| `/autonomo` | Tras un handoff sigue solo con el trabajo ya autorizado, sin esperar tu Enter: /autonomo on\|off |
| `/dock` | Abre el panel de agentes (Agent Dock): subagentes en marcha, misión y tamaño del equipo |
| `/simple` | Activa o desactiva el modo simple: tu tarea como lista de pasos con barra y respuestas cortas |
| `/handoff` | Guarda el estado de la tarea en .claude/estado/nucleo.md y limpia el contexto (/clear) para seguir en una sesión nueva |
| `/nueva` | Cambia de tarea: archiva el estado de la actual, limpia el contexto y deja la tarea nueva escrita en el prompt |
| `/autosave` | Guardado automático del estado en segundo plano con el modelo (gasta tokens; apagado por defecto): /autosave on\|off\|status |
| `/anterior` | Muestra la última respuesta de la conversación anterior al último /clear de este proceso |
