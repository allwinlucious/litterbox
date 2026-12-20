// litterbox for OpenCode: gives OpenCode the kitty rules and feeds its session events
// to litterbox-hook, which colours the tab and raises alerts, as the other CLIs' hooks do.
// install.sh loads this file from ~/.config/opencode/plugins/litterbox.js.
// It needs OpenCode's server to run in the agent's own window (a private server), which
// install.sh sets with `opencode service set disabled true`.
import { execFile, execFileSync } from "node:child_process"
import { fileURLToPath } from "node:url"

const HOOK = fileURLToPath(new URL("./litterbox-hook", import.meta.url))
const EVENTS = {
  "session.execution.started": "running",
  "permission.asked": "needs",
  "form.created": "needs",                 // the agent asks the user a question
  "permission.replied": "running",
  "form.replied": "running",
  "session.execution.failed": "failed",
  "session.execution.interrupted": "cancel",
  "location.shutdown": "end",
}
const DONE = ["session.execution.succeeded", "session.execution.failed", "session.execution.interrupted"]

function hook(event, data) {
  return new Promise((resolve) => {
    const p = execFile(HOOK, ["opencode", event], { timeout: 5000 }, () => resolve())
    p.stdin.on("error", () => {})
    p.stdin.end(JSON.stringify({ cwd: process.cwd(), ...data }))
  })
}

export default {
  id: "litterbox",
  async setup(ctx) {
    let rules = ""
    try {
      rules = execFileSync(HOOK, ["opencode", "session-start"], { input: JSON.stringify({ cwd: process.cwd() }), timeout: 5000 })
        .toString().trim()
    } catch {}
    if (rules) await ctx.session.hook("context", (e) => { e.system.push({ type: "text", text: rules }) })

    // Subagents run executions of their own inside the user's turn: the turn is over
    // only when no execution is left running.
    const running = new Set()
    ;(async () => {
      for await (const e of ctx.event.subscribe({})) {
        const id = e.data && e.data.sessionID
        if (e.type === "session.execution.started" && id) running.add(id)
        let event = EVENTS[e.type]
        if (DONE.includes(e.type)) {
          running.delete(id)
          if (running.size) continue
          event = event || "stop"
        }
        if (event) await hook(event, { message: e.data && (e.data.message || e.data.title) })
      }
    })().catch(() => {})
  },
}
