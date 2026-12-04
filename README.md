# claude-plugins

Claude Code plugins from ourstudio.

| Plugin | What it does |
|---|---|
| [team-memory](plugins/team-memory) | Shared Claude Code memory for a team, stored in a git repo |
| [herdr-resume](plugins/herdr-resume) | Brings Claude Code sessions in Herdr back after a reboot or crash, with `claude --resume` |

## Install

```sh
claude plugin marketplace add ourstudio-se/claude-plugins
claude plugin install team-memory@ourstudio
claude plugin install herdr-resume@ourstudio
```

## Contributing

Changes to `main` go through a reviewed pull request, since plugin code runs on every user's machine.

Run the tests with the vendored [bats-core](tests/bats/VERSION):

```sh
tests/bats/bin/bats tests/team-memory tests/herdr-resume
```

## License

[MIT](LICENSE)
