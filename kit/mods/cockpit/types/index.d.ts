export type Eat = { name: string; tokens: number }

export type Ctx = {
  tokens: number
  limit: number
  window?: number
  usd?: number
  rate5h?: number
  rate7d?: number
  eating: Eat[]
}

export type Cache = { lastAt: number; ttlMs: number; cold: number; turns: number }

export type AgentRow = {
  id: string
  description: string
  type: string
  status: string
  startedAt: number
  lastActiveAt: number
  endedAt?: number
  activity: string
  // How its run ended, from `agent.report`: the status it keeps once it leaves `$.agent.list()`.
  outcome?: 'completed' | 'failed' | 'killed'
  model?: string
  tokens?: number
  lastRequestAt?: number
}

// Background work that is not a subagent (a shell, a monitor, a workflow): it keeps the Dock LIVE until it ends.
// `agentId`: the subagent that started it; absent for the main loop or when only the Stop snapshot named it.
export type BgRow = { id: string; type: string; description: string; startedAt: number; agentId?: string }

export type TaskRow = { id: string; subject: string; status: 'pending' | 'in_progress' | 'completed'; activeForm?: string }

// `isDeferred`: the band says the automatic handoff saved and the /clear waits for the person's next prompt.
export type Handoff = { phase: 'idle' | 'confirm' | 'working' | 'waiting' | 'done' | 'error'; msg?: string; isDeferred?: boolean }

// `handoff --estado`: the share of the cap and who owns the state (null: nobody, or no project).
export type Estado = { pct: number; bytes: number; tope: number; dueno: { sesion: string; vigente: boolean; isMine: boolean } | null; isSlot?: boolean; linkedTo?: string }

// The silent synthesis: when (ISO) and how many times it saved, and the dirty reason that asked for it.
// `isOn` mirrors the switch (opt-in); `halted` is why it stopped by itself (after repeated failures), '' otherwise.
export type Autosave = { ultima: string; n: number; motivo: string; isOn: boolean; halted: string }

export type Turn = { isRunning: boolean; startedAt: number; activity: string; mission: string }

declare module 'claude-code' {
  interface PluginState {
    cockpit: {
      isSimple: boolean
      team: number
      ctx: Ctx | null
      cache: Cache
      warned: number
      agents: AgentRow[]
      background: BgRow[]
      tasks: TaskRow[]
      summary: string
      handoff: Handoff
      receipt: string
      turn: Turn
      now: number
      estado: Estado | null
      autonomous: boolean
      continuity: string
      isMissionOpen: boolean
      isAutoQueued: boolean
      autosave: Autosave
    }
  }
}
