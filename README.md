<div align="center">

# litterbox

**Your coding agents, house-trained for [kitty](https://sw.kovidgoyal.net/kitty/).**

Tab status, helper panes, workflow tabs and teammate splits for
Claude Code, Codex, Cursor CLI, Antigravity and OpenCode, without giving up your focus.

[![CI](https://github.com/allwinlucious/litterbox/actions/workflows/ci.yml/badge.svg)](https://github.com/allwinlucious/litterbox/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS | Linux](https://img.shields.io/badge/platform-macOS%20%7C%20Linux-lightgrey)
![kitty 0.51+](https://img.shields.io/badge/kitty-0.51%2B-orange)

[Install](#install) · [Features](#features) · [Agents](#supported-agents) · [Stage tabs](#stage-tabs) · [How it works](#how-it-works) · [FAQ](#faq)

</div>

<p align="center">
  <img src="assets/demo.gif" alt="A Claude Code lead ships a C++ release in kitty: it asks one scoping question, spawns bench and docs teammates as split panes, opens lint, a live simulation and a benchmark plot beside itself, then runs build, test, a Cursor review and ship each in its own stage tab. The test tab turns red, the lead fixes the bug, reruns it and pushes the v0.4.0 tag." width="100%">
</p>

---

## Why

Running several coding agents in one terminal gets messy fast. You can't tell which one is waiting on you, helpers steal your focus, and every tool invents its own way to show output. [cmux](https://github.com/manaflow-ai/cmux) solved this by building a new terminal. **litterbox does it inside the terminal you already use:** kitty has the window, tab and remote-control features it needs, so litterbox connects them to your agents through each agent's own hooks.

```text
 ┌ api · Claude Code ┐┌ web · Codex ┐┌ review · api ┐┌ docs · Cursor ┐
 │      running      ││ needs input ││    failed    ││     idle      │
 └───────────────────┘└─────────────┘└──────────────┘└───────────────┘
 ┌──────────────────────────────────────┬──────────────────────────────┐
 │                                      │ dev server   (kpane run)     │
 │  claude                              ├──────────────────────────────┤
 │  > add the login page …              │ npm test --watch             │
 │                                      ├──────────────────────────────┤
 │                                      │ screenshot.png (kpane image) │
 └──────────────────────────────────────┴──────────────────────────────┘
```

## Features

- **Tab status at a glance.** Tabs turn blue while an agent works, orange when it needs you, red when it fails, and clear when it's done. Cursor and Antigravity have no hook for "needs you", so their tab turns orange within seconds of a prompt it recognises on screen, or else when the screen hasn't changed for 45 seconds mid-turn (set `LITTERBOX_QUIET` to change it), and blue again once you answer. If you're looking elsewhere, you get the bell and a desktop alert such as *"Codex · Completed in web"*.
- **Helpers that stay out of your way.** Agents open dev servers, test watchers and shells in one column beside themselves with `kpane`, read their output, and close them when finished. Your focus never moves.
- **Images in the terminal.** Agents show screenshots and plots in a split with `kpane image`, using `kitten icat`.
- **Workflow stages as tabs.** `stage review -- codex review --base main` runs a step of your workflow in its own tab and returns its exit code. Outside kitty, the same line just runs the command.
- **An agents board.** `kpane board` opens a live board beside the lead. It shows each stage tab it started, with the CLI and model there, its state and how long it has run, plus each CLI's usage limits (Claude Code, Codex, Antigravity, Cursor on team plans, and OpenCode's spend).
- **Claude Code teammates as splits.** Agent-team teammates open as kitty splits beside the lead through a small tmux stand-in. You don't need tmux.
- **House rules.** At session start, each agent learns how to behave in your terminal: never steal focus, never touch windows it didn't open, and never type into another agent's window.
- **Invisible elsewhere.** Outside kitty the hooks do nothing, so the same config works over ssh, in other terminals and in CI.

## Supported agents

| | Claude Code | Codex | Cursor CLI | Antigravity | OpenCode ³ |
|---|:---:|:---:|:---:|:---:|:---:|
| House rules at session start | ✅ | ✅ | ✅ | ✅ | ✅ |
| Running and done status, alerts | ✅ | ✅ | ✅ | ✅ | ✅ |
| Failed status | ✅ | — ¹ | ✅ | ✅ | ✅ |
| Needs-input status | ✅ | ✅ | — ¹ | — ¹ | ✅ |
| `kpane`, `stage`, images | ✅ | ✅ | ✅ | ✅ | ✅ |
| Teammates as splits | ✅ | — ² | — ² | — ² | — ² |

<sub>¹ The agent has no hook event for it. ² Only Claude Code drives tmux for its teammates. Cursor CLI runs these hooks in interactive mode; `--print` and ACP sessions skip some of them. ³ OpenCode has no hook files: install.sh adds a plugin (`~/.config/opencode/plugins/litterbox.js`) that passes its events to the same hook. A plugin runs in OpenCode's server, so install.sh also gives each OpenCode its own server, in its own window, instead of the shared background one (`opencode service set disabled true`; uninstall undoes it).</sub>

## Install

**Requirements:** kitty 0.51 or later on macOS or Linux, with the `splits` layout enabled (helpers line up in a column when it is the tab's active layout); Python 3.7+ at `/usr/bin/python3`, `jq` and `git`; and at least one of `claude`, `codex`, `cursor-agent`, `agy` or `opencode`.

```bash
git clone https://github.com/allwinlucious/litterbox ~/.local/share/litterbox
~/.local/share/litterbox/install.sh
```

Then restart kitty. In Codex, run `/hooks` once to trust the new hooks.

<details>
<summary><b>What the installer changes</b></summary>

<br>

- **Agent hooks:** added to `~/.claude/settings.json`, `$CODEX_HOME/hooks.json`, `~/.cursor/hooks.json` and `~/.gemini/config/hooks.json`. Your existing hooks are kept.
- **kitty remote control:** turned on in `kitty.conf` (`allow_remote_control socket-only`), with the socket in a folder only you can use: kitty's temp folder on macOS, `$XDG_RUNTIME_DIR` on Linux. If your config, or a file it includes, already sets remote control, the installer leaves it alone and tells you what's needed.
- **Shell:** `~/.zshrc` or `~/.bashrc` loads `shell/init.sh`, so `claude` starts with the tmux stand-in in kitty.
- **Commands:** `kpane` and `stage` are linked into `~/.local/bin`.

Every file is backed up before it changes (`*.bak-litterbox-<time>`). Writes are atomic and follow symlinked dotfiles. Running the installer twice changes nothing, and a config it can't parse safely is reported and left untouched.

</details>

| Option | |
|---|---|
| `--agents claude,codex` | Only these agents: `claude`, `codex`, `cursor`, `agy` |
| `--dry-run` | Show what would change |
| `--no-kitty-conf`, `--no-shell` | Leave `kitty.conf` or your shell rc alone |
| `--uninstall` | Remove everything litterbox added |

**Update:** `git -C ~/.local/share/litterbox pull && ~/.local/share/litterbox/install.sh`

### Let your agent install it

> Install litterbox by following https://github.com/allwinlucious/litterbox/blob/main/INSTALL-FOR-AGENTS.md

The agent previews the changes, asks you, and then installs.

## Usage

Agents learn these commands at session start, so you rarely type them yourself.

```bash
kpane run --title "dev server" -- npm run dev   # helper split beside the agent
kpane run --hold -- npm test                    # keep the output after it exits
kpane shell                                     # a shell for you
kpane image shot.png                            # show images
kpane board                                     # the agents board: stages and usage
kpane remote set NAME --title T --place cloud --cli claude --model opus --state running   # an agent elsewhere, on the board
kpane ls                                        # list your helpers
kpane read <id> --lines 80                      # read a helper's output
kpane close <id> | --all
```

## Stage tabs

Write your workflow as an ordinary [Agent Skill](https://agentskills.io/), for any agent, and call `stage` at each step. The skill never needs to mention kitty.

```bash
stage review -- codex review --base main   # runs the step and exits with its code
stage plan                                 # a step the agent does itself: tab title "plan · <repo>"
stage --done                               # clear that title
```

| | In kitty | Anywhere else |
|---|---|---|
| Where it runs | Its own background tab, `review · <repo>`; your focus stays put (`--focus` brings the tab to the front) | Inline |
| While running | Blue tab | — |
| Passes | Tab closes (`--keep` keeps it) | Exit 0 |
| Fails | Tab turns red and stays open | Its exit code |
| Output | The last 80 lines and its exit code | As usual |

**Panels.** `--panel "TITLE=COMMAND"` opens something to watch beside the stage, such as a log or a diff. Repeat it for more:

```bash
stage build --panel "log=tail -F build.log" --panel "changes=while git diff --stat; do sleep 2; clear; done" -- make
stage plan --panel "plan=tail -F plan.md"      # beside the agent; `stage --done` closes it
```

The title is everything before the first `=`, the command everything after it; neither may be empty. The command runs with `sh -c` in the stage's working folder, and its output stays on screen after it ends. Panels open in the stage's own tab just before its command starts, and close with it. They stay while a failed or `--keep` stage is open. A panel that can't start never changes the stage's exit code, and outside kitty panels are ignored.

**The board.** `kpane board` opens one window beside the agent that lists the stage tabs it started:

```text
╭─ agents ──────────────────────────────────────────────────────────────╮
│ ◆ lead  claude                                                        │
│  ├•●──────────•●───── build·A        codex gpt-6.2-sol  ◐ working  12:06 │
│  ├─────────────────── review·A       claude sonnet      ● needs you  3:14 │
│  └─────────────────── test·A         -                  ✗ failed     0:20 │
╰───────────────────────────────────────────────────────────────────────╯
╭─ usage ───────────────────────────────────────────────────────────────╮
│ claude  5h ▰▰▰▱▱  60% ↻35:37  7d ▰▰▱▱▱  32% ↻5d21                      │
│ codex   5h ▰▰▰▰▱  83% ↻1h36   wk ▰▱▱▱▱  24% ↻6d10  ⚠                  │
│ cursor  mo ▰▰▰▰▰  92% ↻11d $1155/$1250                                │
│ agy gem 5h ▰▱▱▱▱  25% ↻3h50   wk ▰▰▰▱▱  58% ↻3d02                     │
│ agy c+g wk ▰▰▰▰▰ 100% ↻3d22  ⚠                                        │
╰───────────────────────────────────────────────────────────────────────╯
```

Dots run along the line of a working agent, "needs you" pulses, and a limit at 80% or more turns red. States come from the same hooks as the tab colours, and the CLI and model from the processes in each tab. Codex usage comes from Codex itself (its app-server), every 2 minutes, one line per account: `~/.codex`, and each `~/.codex-NAME` folder with a login of its own, shown as `codex NAME`; with one account and no answer, from its newest session file. Cursor's (team and Enterprise plans) is this month's spend against your limit, as `mo 92% $1155/$1250`: every 5 minutes the board asks Cursor, with the login the Cursor CLI saved in the macOS keychain, and saves only the numbers, in `usage/cursor.json` under the state folder, readable only by you. Antigravity's comes from `agy usage --json`, also every 5 minutes, one line per model group (`gem` for Gemini, `c+g` for Claude and GPT), saved in `usage/agy.json`; once a group's weekly window is full, its 5h window is left out, since it no longer matters. OpenCode's is what it has spent this month on each signed-in provider, from `opencode stats`, one line each, as `oc google mo $1.20` (Meta shows as `oc muse`), with no gauge: an API key has no limit to show. It counts the sessions OpenCode still has, so deleting sessions lowers it. Claude Code's comes from litterbox's status line, which the installer adds if you have none; it shows `5h 60% · 7d 32%` under the prompt. Running `kpane board` again replaces the board.

**Agents elsewhere.** The board also shows agents that are not tabs here, such as cloud sessions or sessions on another computer, from one JSON file each in `remote/` under the state folder. `kpane remote set NAME --title … --place … --cli … --model … --state …` writes one and `kpane remote rm NAME` removes it; anything that can run a command can feed the board. With such entries the agents are grouped by place (Mac, PC, Cloud), and a title with a `--url` is a clickable link. An entry with no update for 10 minutes is dimmed as "no news for N min", a done or failed one leaves after 10 minutes, and `--lead ID` keeps one to that lead's board.

Running a stage again replaces its tab. `--timeout S` stops waiting with exit 124 while the stage keeps running; `kpane wait <id>` picks it up again.

**Tip:** list your stages in the skill's frontmatter, as in `metadata: {stages: "plan build review test docs lint push pr ci"}`.

## Claude Code teammates

With [agent teams](https://code.claude.com/docs/en/agent-teams) on, Claude Code opens teammates in split panes only inside tmux or iTerm2. litterbox starts `claude` with `TMUX` pointing at a stand-in that turns those tmux commands into kitty splits. Teammates stack in one column beside the lead, and focus stays with you. If you already have a `claude` alias, litterbox leaves it alone; wrap it to get teammate panes: `alias claude='litterbox_env command claude --model opus'`.

- `LITTERBOX_TEAMS=0` turns this off.
- To wrap your own launcher, use `alias c='litterbox_env claude --model opus'`.

## How it works

```text
 agent hook ──▶ hooks/litterbox-hook AGENT EVENT
                 ├─ session-start ─▶ house rules into the agent's context (in its format)
                 └─ running │ needs │ stop │ failed ─▶ kitten @ ─▶ tab colour, bell, desktop alert
 agent shell ──▶ kpane / stage ──▶ kitten @ launch ─▶ splits and tabs beside the agent
 claude ──▶ TMUX=stand-in ──▶ tmux-shim/tmux ──▶ kitten @ ─▶ teammate splits
```

| Path | Role |
|---|---|
| `hooks/litterbox-hook` | The one hook every agent calls. It answers in each agent's own format. |
| `rules.md` | The house rules agents get at session start |
| `bin/kpane` | Helper windows and stage tabs |
| `bin/stage`, `bin/stage-run` | Workflow stages: a tab in kitty, inline elsewhere |
| `lib/board.py` | The agents board (`kpane board`) |
| `lib/remote.py` | Board entries for agents that work elsewhere (`kpane remote`) |
| `hooks/litterbox-statusline` | Claude Code status line: shows usage and saves it for the board |
| `tmux-shim/` | The tmux stand-in for Claude Code teammates |
| `shell/init.sh` | Starts `claude` with the stand-in |
| `lib/install.py` | The installer |

Runtime files such as stage logs live in `${XDG_STATE_HOME:-~/.local/state}/litterbox`.

## FAQ

<details>
<summary><b>Does it change anything outside kitty?</b></summary>
<br>
No. The hooks check for kitty's remote-control socket and do nothing without it. They still give each agent the reply it expects, so nothing breaks. <code>stage</code> runs commands inline.
</details>

<details>
<summary><b>Is turning on kitty remote control safe?</b></summary>
<br>
litterbox uses <code>socket-only</code>, so programs can't send control commands by printing escape codes. The socket lives in a folder only your user can open.
</details>

<details>
<summary><b>Why does Codex ask me to trust hooks?</b></summary>
<br>
Codex runs user hooks only after you've reviewed them. Run <code>/hooks</code> once after installing, and again after updates that change the hooks.
</details>

<details>
<summary><b>How do I remove it?</b></summary>
<br>
Run <code>~/.local/share/litterbox/install.sh --uninstall</code>. It removes exactly what it added.
</details>

## Roadmap

- [ ] Browser pane (`kpane browser URL`) using a WebKit build of [KittyBrowser](https://github.com/graiz/KittyBrowser)
- [ ] Plugin manifests for each agent's plugin directory

## Contributing

Issues and pull requests are welcome.

```bash
tests/run.sh                    # unit tests: fake kitten, throwaway HOME
docker compose run --rm test    # the same on Linux, plus shellcheck
bash tests/live/test_stage.sh   # live tests, run from a kitty window
```

## Credits

The window rules, status colours and teammate stand-in follow ideas from [cmux](https://github.com/manaflow-ai/cmux). No cmux code is used. Built on [kitty](https://sw.kovidgoyal.net/kitty/) by Kovid Goyal.

## License

[MIT](LICENSE)
