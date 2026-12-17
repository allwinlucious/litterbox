# Installing litterbox (instructions for coding agents)

You are installing litterbox for the user. It changes files in their home folder, so show them what will change and get a yes before changing anything.

1. **Check the basics.** Run `command -v kitty kitten jq git` and check `/usr/bin/python3 --version` is 3.7 or later. If `kitty` or `kitten` is missing, stop and tell the user that litterbox needs the kitty terminal. If `jq` is missing, ask the user to install it with their package manager. Don't install it yourself.

2. **Get the code.** If `~/.local/share/litterbox` doesn't exist:
   ```bash
   git clone https://github.com/allwinlucious/litterbox ~/.local/share/litterbox
   ```
   If it exists, update it with `git -C ~/.local/share/litterbox pull`.

3. **Preview.** Run `~/.local/share/litterbox/install.sh --dry-run` and show the user its output: which agents it found, and which files it would change.

4. **Ask.** Ask the user whether to go ahead. Mention any lines starting with `note:`. If they only want some agents, use `--agents claude,codex` (choices: `claude`, `codex`, `cursor`, `agy`). If they don't want their `kitty.conf` or shell rc touched, add `--no-kitty-conf` or `--no-shell`.

5. **Install.** Run the same command without `--dry-run`. Every changed file is backed up next to itself as `*.bak-litterbox-<time>`.

6. **Finish.** Tell the user:
   - Restart kitty, then start agents from a kitty window. The hooks load at the start of the next session.
   - In Codex, run `/hooks` once to trust the new hooks.
   - If a note said `kitty.conf` already sets remote control, litterbox needs `allow_remote_control socket-only` and a `listen_on unix:...` socket (for example `listen_on unix:kitty-{kitty_pid}`, which kitty puts in its own temp folder). Offer to change those lines, and only change them if the user says yes.
   - If a note mentions `splits` or `PATH`, explain it and offer to fix it, again only with a yes.
   - If the installer printed `problem:` lines, those files were left unchanged. Show them to the user; don't edit those files by hand.
   - To remove it later: `~/.local/share/litterbox/install.sh --uninstall`.

Don't edit the agents' hook files, `kitty.conf` or shell rc files by hand. The installer marks what it adds, so `--uninstall` can remove exactly that.
