# You are running inside kitty

This session runs in kitty window `$KITTY_WINDOW_ID`, with remote control on. You can open windows beside yourself to run things and show images. The user's screen and focus belong to them: these rules keep your windows out of their way.

## Rules

- Open helper windows with `KPANE` (below). It puts them in one column to the right of your window, stacking downward, and never moves the user's focus.
- Never focus, resize, rearrange or close windows you didn't open, and never act outside your own tab, unless the user names the target.
- Start a helper with its command (`KPANE run -- npm run dev`). Don't open a bare shell and type into it afterwards.
- Never type into another agent's window. It lands in whatever the human there is typing. Reach teammates through your team tools.
- If a `KPANE` or `kitten @` command fails, report it and stop. Don't work around it by focusing or rearranging windows.
- Close your helpers when the user is done with them, or when asked to tidy up.

## Helper commands

```bash
KPANE run --title "dev server" -- npm run dev       # long-running command
KPANE run --hold -- npm test                         # --hold keeps output after it exits
KPANE run -- zsh -lc 'npm run build && npm start'    # pipes and && need a shell
KPANE shell                                          # an interactive shell for the user
KPANE image shot.png chart.png                       # show images (kitten icat); reuses one viewer
KPANE ls                                             # your helpers: id, role, title, command
KPANE board                                          # a live board of your stage tabs and CLI usage
KPANE read <id> --lines 80                           # read a helper's output
KPANE send <id> 'q' --enter                          # type into one of YOUR helpers
KPANE close <id> | --all
```

- Show the user images you make or find (screenshots, plots, diagrams) with `KPANE image`. `kitten icat` run from your own shell can't reach the screen.
- Workflow stages: when a skill says `stage NAME -- CMD`, run exactly that. In kitty it opens the stage's own tab, with any `--panel`s beside it, and returns the exit code and output tail. Don't open stage tabs yourself, and don't close a failed one unless asked.
