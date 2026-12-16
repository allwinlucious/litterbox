# kitty-agents

Make [kitty](https://sw.kovidgoyal.net/kitty/) a good home for coding agents: Claude Code, Codex, Cursor CLI and Antigravity.

- **Tab status.** Each agent's tab turns blue while it works, orange when it needs your input, red when it fails, and plain when it's done. If you're looking elsewhere, you get the bell and a desktop alert ("Codex · Completed in my-app").
- **Helper windows.** Agents open a dev server, test watcher or shell in a split beside themselves with `kpane`, read its output, and close it when done. Your focus never moves.
- **Images.** Agents show you screenshots and plots in a split (`kpane image`, using `kitten icat`).
- **Workflow stages in tabs.** `stage review -- codex review --base main` runs a step of your workflow in its own tab and returns its exit code. Outside kitty, the same line just runs the command.
- **Claude Code teammates as panes.** Agent-team teammates open as kitty splits beside the lead, through a small tmux stand-in. No tmux needed.
- **House rules.** Each agent is told, at session start, to keep out of your way: never steal focus, never touch windows it didn't open, never type into another agent's window.

Nothing changes outside kitty: the hooks do nothing there, and `stage` runs commands in place.

## What each agent gets

| | Claude Code | Codex | Cursor CLI | Antigravity |
|---|---|---|---|---|
| Rules at session start | yes | yes | yes | yes |
| Running / done colours and alerts | yes | yes | yes | yes |
| "Failed" colour and alert | yes | no event for it | yes | yes |
| "Needs input" colour and alert | yes | yes (approval prompts) | no event for it | no event for it |
| `kpane`, `stage`, images | yes | yes | yes | yes |
| Teammates as split panes | yes (agent teams) | — | — | — |

Cursor CLI runs these hooks in its interactive mode; `--print` and ACP sessions currently skip some of them.

## Requirements

- kitty (tested with 0.51) on macOS or Linux, with the `splits` layout enabled (`enabled_layouts splits,stack`, or `*`): helpers and teammates open as splits
- `python3`, `jq`, `git`
- One or more of: `claude`, `codex`, `cursor-agent`, `agy`

## Install

```bash
git clone https://github.com/allwinlucious/kitty-agents ~/.local/share/kitty-agents
~/.local/share/kitty-agents/install.sh
```

Then restart kitty. In Codex, run `/hooks` once to trust the new hooks.

The installer finds the agents you have and:

- adds its hooks to each agent's user config (`~/.claude/settings.json`, `~/.codex/hooks.json`, `~/.cursor/hooks.json`, `~/.gemini/config/hooks.json`), keeping your existing hooks
- turns on kitty remote control in `kitty.conf`: `allow_remote_control socket-only`, with the socket in a folder only you can use (kitty's temp folder on macOS, `$XDG_RUNTIME_DIR` on Linux). If your config (or a file it includes) already sets remote control, it leaves it alone and tells you what's needed
- loads `shell/init.sh` from `~/.zshrc` or `~/.bashrc`, so `claude` starts with the tmux stand-in in kitty
- links `kpane` and `stage` into `~/.local/bin` (make sure that's on your `PATH`)

It backs up every file it changes (`*.bak-kitty-agents-<time>`), writes atomically, follows symlinked dotfiles, and running it again changes nothing. A config it can't parse safely is left alone and reported. `CODEX_HOME` is respected.

| Option | |
|---|---|
| `--agents claude,codex` | only these agents (`claude`, `codex`, `cursor`, `agy`) |
| `--dry-run` | show what would change |
| `--no-kitty-conf`, `--no-shell` | leave `kitty.conf` or your shell rc alone |
| `--uninstall` | remove everything it added |

**Update:** `cd ~/.local/share/kitty-agents && git pull && ./install.sh`

### Or let your agent install it

Tell your agent:

> Install kitty-agents by following https://github.com/allwinlucious/kitty-agents/blob/main/INSTALL-FOR-AGENTS.md

It shows you what will change and asks before running the installer.

## Commands

```bash
kpane run --title "dev server" -- npm run dev   # helper split beside the agent
kpane run --hold -- npm test                    # keep the output after it exits
kpane shell                                     # a shell for you
kpane image shot.png                            # show images
kpane ls | read ID --lines 80 | send ID 'q' --enter | close ID|--all
```

Agents learn these at session start; you rarely type them yourself.

## Stage tabs

A workflow skill (any [Agent Skill](https://agentskills.io/), for any agent) calls `stage` at each step and never mentions kitty:

```bash
stage review -- codex review --base main   # runs the command, exits with its code
stage plan                                 # a step the agent does itself: tab title "plan · <repo>"
stage --done                               # clear that title
```

- In kitty, the command runs in a background tab titled `review · <repo>` without moving your focus. The tab is blue while it runs. When it passes, the tab closes (`--keep` keeps it); when it fails, it turns red and stays open. Running the stage again replaces its tab. `stage` prints the last 80 lines of output.
- `--timeout S` stops waiting with exit 124 while the stage keeps running; `kpane wait ID` picks it up again. Exit 125 means the tab was closed before the command finished.
- Anywhere else (another terminal, ssh, CI) the command runs in place.
- A suggested convention: list the stages in your skill's frontmatter, `metadata: {stages: "plan build review test docs lint push pr ci"}`.

## Claude Code teammates

With [agent teams](https://code.claude.com/docs/en/agent-teams) on, Claude Code puts teammates in split panes only inside tmux or iTerm2. In kitty, `shell/init.sh` starts `claude` with `TMUX` pointing at a stand-in (`tmux-shim/tmux`) that turns the tmux commands Claude sends into kitty splits. Teammates stack in one column beside the lead, and focus stays with you.

- `KITTY_AGENTS_TEAMS=0` turns it off.
- Wrap your own launcher the same way: `alias c='_kitty_agents_env claude --model opus'`.

## How it works

| File | What it does |
|---|---|
| `hooks/kitty-agents-hook` | The one hook every agent calls: loads `rules.md` at session start, sets the tab colour and alerts, and answers in each agent's format |
| `rules.md` | What agents are told at session start |
| `bin/kpane` | Helper windows and stage tabs beside the calling agent |
| `bin/stage`, `bin/stage-run` | Workflow stages: a tab in kitty, inline elsewhere |
| `tmux-shim/tmux`, `tmux-shim/pane-runner` | tmux stand-in for Claude Code teammates |
| `shell/init.sh` | Starts `claude` with the stand-in in kitty |
| `lib/kittylib.py` | Shared `kitten @` helpers |
| `lib/install.py` | The installer |

Runtime files (stage logs, tmux log) live in `${XDG_STATE_HOME:-~/.local/state}/kitty-agents`.

## Tests

```bash
tests/run.sh                    # unit tests (fake kitten, throwaway HOME)
docker compose run --rm test    # the same on Linux, plus shellcheck
bash tests/live/test_stage.sh   # live tests: run from a kitty window; opens and closes tabs
```

## Credits

The window rules, status colours and the teammate tmux stand-in follow ideas from [cmux](https://github.com/manaflow-ai/cmux), a macOS terminal built for coding agents. No cmux code is used.

## License

MIT
