# 14 · Capas: qué hace cada una, en qué orden y quién gana

El kit (scc) es la base. Otras dos piezas del mismo ecosistema se apoyan en él; se describen aquí solo para
saber cuándo hace falta cada una, no para instalarlas desde este repo.

| Capa | Qué hace | Cuándo usarla |
|---|---|---|
| **scc** (este kit) | La base de Claude Code: guards de `PreToolUse`, estado de proyecto en `.claude/estado/nucleo.md` con su CLI `handoff`, plantillas, agentes y skills del método, `doctor.sh` | Siempre. Es lo único que hace falta para trabajar con Claude Code |
| **capa-ia** | Lleva las mismas reglas y los mismos guards a Codex, omo y opencode, para que las tres herramientas se comporten igual | Cuando, además de Claude Code, usas alguna de esas tres |
| **mando** | Orquestación multiagente: un worktree por agente, reservas de fichero, informes entre agentes y un guard que impone los roles. Es una pieza **en pruebas** y hoy **solo dirige su propio repositorio** | Solo si vas a coordinar varios agentes en paralelo y aceptas probar algo aún sin estabilizar |

## Orden de instalación

1. **scc**, con `bash kit/install.sh` y la verificación de `bash kit/doctor.sh` ([02 · Instalación](02-install.md)).
2. **capa-ia**, después: parte de lo que scc ya dejó en `~/.claude` y lo proyecta a las otras herramientas. Sin scc no hay nada que proyectar.
3. **mando** no entra en la primera transferencia. Si más adelante lo usas, va el último y se instala sobre un scc que ya pasa `doctor.sh`.

Cada capa trae su propio instalador y su propio diagnóstico; ninguno sustituye al de scc.

## Quién gana ante un solape

| Solape | Qué ocurre | Quién gana |
|---|---|---|
| **Guards** del kit y guard propio de mando en la misma sesión | Claude Code ejecuta todos los hooks que casan con la herramienta; basta que uno bloquee para que la orden no corra | **El más restrictivo**: se suman, no se sustituyen. El guard de mando solo actúa en el repositorio de mando |
| Dos agentes **`security-reviewer`** (el del kit y el de mando) | Mismo nombre, funciones distintas: el del kit revisa vulnerabilidades de código; el de mando cierra la etapa de seguridad de una feature con su informe | **El del proyecto**: Claude Code da precedencia a un agente de `.claude/agents/` del proyecto sobre uno de `~/.claude/agents/`. Fuera del repositorio de mando solo existe el del kit |
| Clave **`sandbox`** de `settings.json` (la pieza `--con sandbox` del kit, o la que pide mando) | Las dos escriben la misma clave | **La que ya estaba**: el kit no pisa una `sandbox` existente y lo dice al instalar ([OPERAR.md](OPERAR.md), «La pieza `sandbox`») |
| La palabra **«handoff»** | En scc es el **estado que pasa entre sesiones**: `handoff` fusiona un borrador en `nucleo.md` ([12 · Metodología](12-metodologia.md)). En mando se llama así a un informe de etapa entre agentes | En esta documentación, y en cualquier orden o aviso del kit, **handoff es siempre el estado entre sesiones** |

Si dudas ante un solape no listado, la regla de seguridad más estricta de las dos es la que vale: las capas
posteriores pueden añadir restricciones, no relajar las del kit ([`SECURITY.md`](../../SECURITY.md)).
