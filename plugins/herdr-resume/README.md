# herdr-resume

Brings Claude Code sessions in [Herdr](https://github.com/herdrdev/herdr-core) back after a reboot or crash. Without it, herdr-core recovers a lost terminal as a plain shell in its last folder. With it, a pane that had Claude open comes back running `claude --resume <session id>`, in the same conversation.

Herdr's own fix is tracked in [herdr-core#510](https://github.com/herdrdev/herdr-core/issues/510). Once that ships, uninstall this plugin.

## Install

```sh
claude plugin install herdr-resume --marketplace ourstudio-se/claude-plugins
```

The hook runs when a Claude session starts, so restart the Claude sessions that are already open (`/exit`, then `claude --continue` in the same pane).

## What it does

At every session start (new, `--resume`, `/resume`, `/clear`), a `SessionStart` hook:

1. Stops at once outside a herdr-core terminal (no `OSC7577_TOKEN` in the environment), and for subagents.
2. Reads the session id Claude passes to the hook.
3. Finds the `claude` process and its terminal device (on Windows: `claude.exe` and its console).
4. Writes one signed OSC 7577 report to that terminal: "if this terminal is lost, run `claude --resume <id>` in `<folder>`". herdr-core checks the signature and saves it. Nothing shows on screen.
5. Labels the terminal `claude.session=<id>`, so `hc get` shows which session is in which pane.

No network calls, nothing written to disk, and every failure exits quietly so Claude always starts.

**What comes back:** only a Claude that was running when the terminal was lost. herdr-core drops the report 2 seconds after the process exits, so a session you quit stays closed. Closing a pane or killing a terminal is final, as in Herdr without the plugin.

## Checking it

After starting Claude in a Herdr pane, `hc get <terminal> --json | jq .labels` shows `claude.session`. To try a recovery, `hc server stop && hc server start` restarts every terminal at once, this session included.

## Platforms

- **Linux:** tested.
- **macOS:** written for it (no `jq`, `shasum` when `sha256sum` is missing); the tests run on macOS in CI.
- **Windows:** tested with herdr-core 0.1.x and the Herdr app, in panes running `powershell.exe` (the only shell herdr-core resumes into on Windows). Claude Code runs the hook with Git Bash, which hands it to `herdr-claude-resume.ps1`: that script finds `claude.exe` up the process tree, attaches to its console and writes the report there. It takes about half a second per session start.

## Requirements

herdr-core with OSC 7577 resume (tested with 0.1.23), `ps`, `base64`, and `sha256sum` or `shasum`. On Windows: Git Bash and Windows PowerShell 5.1 (`powershell.exe`).
