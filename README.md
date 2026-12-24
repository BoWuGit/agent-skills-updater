# Agent Skills Pack & Updater

An opinionated, batteries-included collection of the Agent Skills I use, with one-command installation across Claude Code, Codex, DeepSeek Harness (DSH), Pi, Amp, Cursor, Google Antigravity, and compatible harnesses.

The pack fetches skills directly from their official upstream repositories and provides repeatable updates. On macOS it can also update everything daily with `launchd`, retained logs, and failure notifications.

## Included Skills

| Skill set | What gets installed |
| --- | --- |
| [Cursor](https://github.com/cursor/plugins) | `thermo-nuclear-code-quality-review` |
| [LY Corporation](https://github.com/lycorp-jp/sim-use) | `sim-use` |
| [OpenClaw](https://github.com/openclaw/agent-skills) | `autoreview` |
| [Matt Pocock](https://github.com/mattpocock/skills) | Every non-deprecated skill in the upstream collection |
| [Emil Kowalski](https://github.com/emilkowalski/skills) | `ui-research` |
| [Anthropic](https://github.com/anthropics/claude-plugins-official) | The official, unmodified `code-simplifier` |
| [LCU](https://github.com/amontlabs/lcu) | Updates an already-installed LCU release (excludes Codex, which has native Computer Use) |

See [Skill sources and distribution strategy](docs/skill-sources.md) for provenance, licenses, and the supply-chain model. The design note [What `dsh-find-simplifications` teaches this pack](docs/dsh-find-simplifications-review.md) records the evidence-first simplification rubric used here.

## Quick start

Requirements: Bash, Git, curl, and Python 3. No API key or GitHub token is required for the default public sources.

```bash
git clone https://github.com/BoWuGit/agent-skills-updater.git
cd agent-skills-updater
./install.sh
```

That command:

1. installs the updater under `~/.local/libexec/agent-skills-updater`;
2. exposes `~/.local/bin/update-all-skills`;
3. fetches and installs the complete skill set;
4. detects installed agent harnesses and links skills into them;
5. on macOS, schedules a quiet daily update at 10:00 local time.

Reload or restart your agent harnesses after the first installation.

### Useful installation options

```bash
# Install skills but do not add the macOS daily schedule
./install.sh --no-schedule

# Schedule at 08:30 instead
./install.sh --hour 8 --minute 30

# Also install the sim-use CLI through Homebrew; later scheduled runs keep it updated
./install.sh --with-sim-use-binary

# Explicitly replace conflicting same-name skills
./install.sh --force
```

The installer never replaces an existing, unmanaged skill by default. It prints every conflict it skips. Use `--force` only after reviewing those conflicts.

## Where skills are installed

The canonical upstream checkouts live under:

```text
~/.local/share/agent-skills-updater/
```

`~/.agents/skills` is always targeted. Pi discovers that shared root natively; other harness-specific targets are added when their configuration parent exists:

| Harness | Skill directory |
| --- | --- |
| Claude Code | `~/.claude/skills` |
| Codex | `~/.codex/skills` |
| Amp / agents standard | `~/.config/agents/skills` |
| Pi | `~/.agents/skills` |
| Cursor | `~/.cursor/skills` |
| Google Antigravity | `~/.gemini/config/skills` |
| DeepSeek Harness (DSH) | `$DSH_HOME/skills` or `~/.dsh/skills` |

Launch Antigravity once to initialize `~/.gemini/config`, then run `update-all-skills` or wait for the next scheduled update. You can check the installed skills under **Customizations → Installed**. [Antigravity skills documentation](https://antigravity.google/docs/skills#antigravity-app-skill-locations)

Pi's native `~/.pi/agent/skills` root is intentionally not targeted because Pi would otherwise discover every pack skill twice. Updates remove only redundant Pi symlinks previously created by this pack; user-owned files and directories remain untouched.

DSH also discovers the always-installed `~/.agents/skills` compatibility root. Its native root is linked as well when `$DSH_HOME` (or the default `~/.dsh`) exists, giving DSH its higher-priority `user-dsh` source and supporting custom DSH homes. Declare a custom `DSH_HOME` in the updater config—not only in interactive shell startup—so the macOS LaunchAgent sees it.

Override the exact list in `~/.config/agent-skills-updater/config`:

```bash
export AGENT_SKILLS_TARGETS="$HOME/.claude/skills:$HOME/.codex/skills"
```

## Update manually

```bash
update-all-skills
update-all-skills --dry-run
```

The runner is fail-late: all independent sources are attempted even if one fails.

The `sim-use` updater treats the Homebrew CLI and its bundled skill as one release pair. When the `lycorp-jp/tap/sim-use` formula is already installed, it upgrades the CLI first and then delegates skill installation to the official `sim-use init` command, so the executable supplies its own matching Skill payload. A failed CLI upgrade stops only the sim-use updater before it changes the skill; the other independent skill sources still run. It never installs the formula implicitly—use `./install.sh --with-sim-use-binary` for the initial installation.

The `LCU` updater upgrades an already-installed [amontlabs/lcu](https://github.com/amontlabs/lcu) release via `lcu update --yes` and prunes superseded generations (`--keep 2 --yes` by default). It never installs LCU implicitly, skips cleanly when LCU is absent, and always excludes Codex because Codex ships native Computer Use.

| Status | Meaning | Scheduled notification |
| --- | --- | --- |
| `0` | Every updater succeeded | None |
| `1` or another nonzero status | At least one updater failed | Failure alert |
| `2` | An upstream change needs manual review | Review alert |

## Automatic updates on macOS

The installer uses macOS `launchd`, not cron. Calendar runs missed while the Mac sleeps are coalesced and run after wake.

- LaunchAgent: `~/Library/LaunchAgents/io.github.agent-skills-updater.plist`
- latest log: `~/Library/Logs/agent-skills-updater/latest.log`
- latest status: `~/Library/Logs/agent-skills-updater/latest-status`
- retention: 30 days

Install [`terminal-notifier`](https://github.com/julienXX/terminal-notifier) for clickable alerts; the built-in `osascript` fallback still displays notifications.

```bash
brew install terminal-notifier
```

Run the scheduled wrapper immediately:

```bash
"$HOME/.local/libexec/agent-skills-updater/run-scheduled-update"
```

## Configuration and pinning

`~/.config/agent-skills-updater/config` is a local shell configuration file. Use it to select targets, disable individual skills, opt into conflict replacement, or pin upstream refs to commits/tags. See [`config.example`](config.example).

Most defaults track upstream `main` branches so skills stay current. sim-use instead installs the Skill bundled inside the local CLI to keep its command contract synchronized. Setting `SIM_USE_REF` or `SIM_USE_REPO_URL` explicitly opts into direct Git sourcing and bypasses that pairing. Set `SIM_USE_BINARY_UPDATE=off` to disable automatic upgrades of an already-installed Homebrew formula, or `SIM_USE_BINARY_UPDATE=install` to let the updater install it when absent. For sensitive or reproducible environments, pin revisions and review skill changes before using them.

For LCU, `LCU_UPDATE` accepts `auto` (default) or `off`; `LCU_PRUNE_KEEP` sets how many release generations `lcu prune` retains (default `2`; `0` or `off` disables pruning). Set `LCU_AGENTS` to `auto` or whitespace-separated non-Codex agent IDs (for example `antigravity pi claude-code`) to run `lcu setup` after updating—`codex` is always skipped and `all` is rejected. Override the detected launcher path with `LCU_PREFIX` or `LCU_BIN`.

### Disable individual skills

Set `AGENT_SKILLS_DISABLED` in the config to whitespace-separated **exact skill names** (case-sensitive; no glob patterns). Empty or unset—the default—enables all skills. For example, using placeholder names:

```bash
export AGENT_SKILLS_DISABLED="skill-name another-skill-name"
```

Run `update-all-skills` to apply the selection, then reload your harnesses. When each skill reaches the linking step, a disabled skill is not linked; only managed symlinks are removed from the configured targets (or auto-detected targets when no override is set), plus its legacy `~/.pi/agent/skills` alias even with custom targets. Managed means a symlink pointing to that skill's source or beneath the updater's data directory. Unmanaged symlinks, files, and directories are preserved, even with `AGENT_SKILLS_FORCE=1` or `--force`.

This controls harness exposure, not fetching: upstream payloads remain unchanged and continue to update. It does not remove independent installations or links in other, untargeted directories. Remove a name from the list and update again to re-enable it under the normal conflict rules.

## Uninstall automation

```bash
launchctl bootout \
  "gui/$(id -u)" \
  "$HOME/Library/LaunchAgents/io.github.agent-skills-updater.plist" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/io.github.agent-skills-updater.plist"
rm -f "$HOME/.local/bin/update-all-skills"
rm -rf "$HOME/.local/libexec/agent-skills-updater"
```

Canonical source checkouts and logs are intentionally retained. Remove `~/.local/share/agent-skills-updater` only if you no longer need the installed skill symlink targets.

## 中文说明

运行 `./install.sh` 即可安装这套 Agent Skills，支持 Claude Code、Codex、DeepSeek Harness（DSH）、Pi、Amp、Cursor 和 Google Antigravity。macOS 上默认每天 10:00 自动更新，仅在更新失败或需要人工审核时通知。

更新器默认根据各工具的配置目录创建符号链接：

- **Google Antigravity** 首次启动后会创建 `~/.gemini/config`。随后运行 `update-all-skills` 或等待下次定时更新，即可将技能链接到 `~/.gemini/config/skills`。
- **DSH** 默认使用 `~/.dsh/skills`。如果设置了 `DSH_HOME`，更新器会使用 `$DSH_HOME/skills`。
- **Pi** 直接读取共享目录 `~/.agents/skills`，更新器不会在 `~/.pi/agent/skills` 重复创建链接。

技能包包含 `thermo-nuclear-code-quality-review`、`sim-use`、OpenClaw 的 `autoreview`、Emil Kowalski 的 `ui-research`、Matt Pocock 的全部非废弃技能，以及 Anthropic 的原版 `code-simplifier`。如果已通过 Homebrew 安装 sim-use CLI，更新器默认先升级 CLI，再运行 `sim-use init` 安装配套技能。如果本机已安装 [LCU](https://github.com/amontlabs/lcu)（`amontlabs/lcu`），更新器也会自动运行 `lcu update --yes` 并保留最近 2 个版本；由于 Codex 自带原生 Computer Use，LCU 更新器会排除 Codex。

## Development

```bash
./tests/test.sh
```

## License

The automation code is MIT licensed. Third-party skills are fetched from their official sources at runtime and retain their upstream licenses.
