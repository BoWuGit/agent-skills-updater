#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
runner="$repo_root/bin/run-scheduled-update"
launch_installer="$repo_root/bin/install-launch-agent"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

while IFS= read -r script; do
  bash -n "$script"
done < <(find \
  "$repo_root/bin" \
  "$repo_root/updaters" \
  "$repo_root/lib" \
  "$repo_root/examples" \
  -type f)
bash -n "$repo_root/install.sh"
bash -n "$repo_root/tests/test-disabled-skills.sh"
bash "$repo_root/tests/test-disabled-skills.sh"

make_command_fixture() {
  local name="$1"
  local status="$2"
  cat >"$tmp_dir/$name" <<EOF
#!/usr/bin/env bash
echo "$name fixture"
exit $status
EOF
  chmod +x "$tmp_dir/$name"
}

assert_scheduled_status() {
  local expected="$1"
  local command="$2"
  local logs="$tmp_dir/logs-$expected"
  local actual=0

  SKILL_UPDATE_COMMAND="$command" \
    SKILL_UPDATE_LOG_DIR="$logs" \
    SKILL_UPDATE_NOTIFICATIONS=0 \
    "$runner" || actual=$?

  [[ "$actual" -eq "$expected" ]]
  [[ "$(cat "$logs/latest-status")" -eq "$expected" ]]
  grep -q "fixture" "$logs/latest.log"
  grep -q "Exit status: $expected" "$logs/latest.log"
}

make_command_fixture success 0
make_command_fixture failure 1
make_command_fixture attention 2
assert_scheduled_status 0 "$tmp_dir/success"
assert_scheduled_status 1 "$tmp_dir/failure"
assert_scheduled_status 2 "$tmp_dir/attention"

# A denied terminal-notifier permission must fall back to osascript.
notify_bin="$tmp_dir/notify-bin"
notify_log="$tmp_dir/notify.log"
mkdir -p "$notify_bin"
cat >"$notify_bin/terminal-notifier" <<EOF
#!/usr/bin/env bash
printf 'terminal-notifier\n' >> "$notify_log"
exit 1
EOF
cat >"$notify_bin/osascript" <<EOF
#!/usr/bin/env bash
printf 'osascript\n' >> "$notify_log"
cat >/dev/null
EOF
chmod +x "$notify_bin/terminal-notifier" "$notify_bin/osascript"
SKILL_UPDATE_PATH="$notify_bin:/usr/bin:/bin" \
SKILL_UPDATE_OSASCRIPT="$notify_bin/osascript" \
  "$runner" --test-notification
grep -Fxq 'terminal-notifier' "$notify_log"
grep -Fxq 'osascript' "$notify_log"

launch_home="$tmp_dir/launch home & test"
HOME="$launch_home" "$launch_installer" \
  --hour 7 \
  --minute 5 \
  --update-command "$tmp_dir/success" \
  --no-load \
  --no-test-notification

plist="$launch_home/Library/LaunchAgents/io.github.agent-skills-updater.plist"
[[ -x "$launch_home/.local/libexec/agent-skills-updater/run-scheduled-update" ]]
grep -q '<integer>7</integer>' "$plist"
grep -q '<integer>5</integer>' "$plist"
if command -v plutil >/dev/null 2>&1; then
  plutil -lint "$plist" >/dev/null
fi

create_git_fixture() {
  local repository="$1"
  mkdir -p "$repository"
  git -C "$repository" init -q -b main
  git -C "$repository" config user.name test
  git -C "$repository" config user.email test@example.invalid
}

fixture_root="$tmp_dir/upstreams"
mkdir -p "$fixture_root"
cat >"$fixture_root/thermo-SKILL.md" <<'EOF'
---
name: thermo-nuclear-code-quality-review
description: Test fixture.
---
# Thermo fixture
EOF
cat >"$fixture_root/code-simplifier.md" <<'EOF'
---
name: code-simplifier
description: Official test fixture.
model: opus
---
# Code simplifier fixture
EOF

# A stale package-manager curl must not shadow the OS-provided curl. This can
# happen after migrating an Intel MacPorts installation to Apple Silicon.
broken_curl_bin="$tmp_dir/broken-curl-bin"
broken_curl_marker="$tmp_dir/broken-curl-called"
curl_test_home="$tmp_dir/curl-test-home"
mkdir -p "$broken_curl_bin"
cat >"$broken_curl_bin/curl" <<EOF
#!/usr/bin/env bash
touch "$broken_curl_marker"
exit 86
EOF
chmod +x "$broken_curl_bin/curl"
HOME="$curl_test_home" \
PATH="$broken_curl_bin:$PATH" \
AGENT_SKILLS_DATA_HOME="$curl_test_home/data" \
AGENT_SKILLS_TARGETS="$curl_test_home/skills" \
AGENT_SKILLS_CURL_PROTOCOLS='=https,file' \
THERMO_SKILL_URL="file://$fixture_root/thermo-SKILL.md" \
  "$repo_root/updaters/update-thermo-nuclear-code-quality-review" >/dev/null
if [[ -e "$broken_curl_marker" ]]; then
  echo 'The updater used a shadowing package-manager curl.' >&2
  exit 1
fi

sim_repo="$fixture_root/sim-use"
create_git_fixture "$sim_repo"
mkdir -p "$sim_repo/skills/sim-use/scripts"
cat >"$sim_repo/skills/sim-use/SKILL.md" <<'EOF'
---
name: sim-use
description: Test fixture.
---
EOF
printf 'print("fixture")\n' >"$sim_repo/skills/sim-use/scripts/preflight.py"
printf 'release skill\n' >"$sim_repo/skills/sim-use/release-marker"
git -C "$sim_repo" add .
git -C "$sim_repo" commit -qm fixture
git -C "$sim_repo" tag v0.14.0
bundled_sim_skill="$fixture_root/bundled-sim-use"
cp -R "$sim_repo/skills/sim-use" "$bundled_sim_skill"
printf 'main-only skill\n' >"$sim_repo/skills/sim-use/main-marker"
git -C "$sim_repo" add .
git -C "$sim_repo" commit -qm main-only-skill

# The sim-use updater upgrades an installed Homebrew CLI and delegates Skill
# installation to that binary. Updating main alone would expose a newer command contract.
paired_home="$tmp_dir/paired-home"
paired_bin="$tmp_dir/paired-bin"
paired_brew_log="$tmp_dir/paired-brew.log"
paired_sim_log="$tmp_dir/paired-sim-use.log"
mkdir -p "$paired_bin" "$paired_home/skills"
cat >"$paired_bin/sim-use" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "\$*" >> "$paired_sim_log"
if [[ "\$1" == "--version" ]]; then
  printf '0.14.0\\n'
  exit 0
fi
if [[ "\$1" == "init" && "\$2" == "--dest" && "\$4" == "--force" ]]; then
  rm -rf "\$3/sim-use"
  mkdir -p "\$3"
  cp -R "$bundled_sim_skill" "\$3/sim-use"
  exit 0
fi
exit 4
EOF
cat >"$paired_bin/brew" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "\$*" >> "$paired_brew_log"
if [[ "\$*" == "list --formula lycorp-jp/tap/sim-use" ]]; then
  exit 0
fi
if [[ "\$*" == "upgrade lycorp-jp/tap/sim-use" ]]; then
  exit "\${FAKE_BREW_UPGRADE_STATUS:-0}"
fi
exit 4
EOF
chmod +x "$paired_bin/sim-use" "$paired_bin/brew"
HOME="$paired_home" \
PATH="$paired_bin:$PATH" \
AGENT_SKILLS_DATA_HOME="$paired_home/data" \
AGENT_SKILLS_TARGETS="$paired_home/skills" \
  "$repo_root/updaters/update-sim-use" >/dev/null
grep -Fxq 'list --formula lycorp-jp/tap/sim-use' "$paired_brew_log"
grep -Fxq 'upgrade lycorp-jp/tap/sim-use' "$paired_brew_log"
grep -Fxq "init --dest $paired_home/data/sources/sim-use/skills --force" "$paired_sim_log"
[[ -L "$paired_home/skills/sim-use" ]]
[[ -f "$paired_home/skills/sim-use/release-marker" ]]
[[ ! -e "$paired_home/skills/sim-use/main-marker" ]]

failed_pair_home="$tmp_dir/failed-pair-home"
failed_pair_status=0
HOME="$failed_pair_home" \
PATH="$paired_bin:$PATH" \
AGENT_SKILLS_DATA_HOME="$failed_pair_home/data" \
AGENT_SKILLS_TARGETS="$failed_pair_home/skills" \
FAKE_BREW_UPGRADE_STATUS=9 \
  "$repo_root/updaters/update-sim-use" >/dev/null 2>&1 || failed_pair_status=$?
[[ "$failed_pair_status" -eq 9 ]]
[[ ! -e "$failed_pair_home/data/sources/sim-use" ]]

openclaw_repo="$fixture_root/openclaw"
create_git_fixture "$openclaw_repo"
mkdir -p "$openclaw_repo/skills/autoreview"
cat >"$openclaw_repo/skills/autoreview/SKILL.md" <<'EOF'
---
name: autoreview
description: Test fixture.
---
EOF
git -C "$openclaw_repo" add .
git -C "$openclaw_repo" commit -qm fixture

emil_repo="$fixture_root/emil"
create_git_fixture "$emil_repo"
mkdir -p "$emil_repo/skills/ui-research" "$emil_repo/skills/unrelated"
echo 'version one' >"$emil_repo/skills/ui-research/SKILL.md"
cp "$emil_repo/skills/ui-research/SKILL.md" "$emil_repo/skills/unrelated/SKILL.md"
git -C "$emil_repo" add .
git -C "$emil_repo" commit -qm fixture

matt_repo="$fixture_root/matt"
create_git_fixture "$matt_repo"
mkdir -p "$matt_repo/skills/engineering/fixture-skill" \
  "$matt_repo/skills/engineering/removed-skill" \
  "$matt_repo/skills/deprecated/old-skill"
cat >"$matt_repo/skills/engineering/fixture-skill/SKILL.md" <<'EOF'
---
name: fixture-skill
description: Test fixture.
---
EOF
cp "$matt_repo/skills/engineering/fixture-skill/SKILL.md" \
  "$matt_repo/skills/engineering/removed-skill/SKILL.md"
cp "$matt_repo/skills/engineering/fixture-skill/SKILL.md" \
  "$matt_repo/skills/deprecated/old-skill/SKILL.md"
git -C "$matt_repo" add .
git -C "$matt_repo" commit -qm fixture

pack_home="$tmp_dir/pack-home"
legacy_pi_source="$pack_home/.local/share/agent-skills-updater/sources/legacy/fixture-skill"
mkdir -p \
  "$pack_home/.claude" \
  "$pack_home/.codex" \
  "$pack_home/.dsh" \
  "$pack_home/.gemini/config" \
  "$pack_home/.pi/agent/skills" \
  "$legacy_pi_source"
cp "$matt_repo/skills/engineering/fixture-skill/SKILL.md" "$legacy_pi_source/SKILL.md"
ln -s "$legacy_pi_source" "$pack_home/.pi/agent/skills/fixture-skill"
HOME="$pack_home" \
DSH_HOME='   ' \
THERMO_SKILL_URL="file://$fixture_root/thermo-SKILL.md" \
AGENT_SKILLS_CURL_PROTOCOLS='=https,file' \
SIM_USE_REPO_URL="$sim_repo" \
SIM_USE_REF=main \
SIM_USE_BINARY_UPDATE=off \
OPENCLAW_SKILLS_REPO_URL="$openclaw_repo" \
EMIL_SKILLS_REPO_URL="$emil_repo" \
MATTPOCOCK_SKILLS_REPO_URL="$matt_repo" \
CODE_SIMPLIFIER_SKILL_URL="file://$fixture_root/code-simplifier.md" \
LCU_PREFIX="$pack_home/.local/share/lcu" \
  "$repo_root/install.sh" --no-schedule

update_command="$pack_home/.local/bin/update-all-skills"
[[ -x "$update_command" ]]
for target in \
  "$pack_home/.agents/skills" \
  "$pack_home/.claude/skills" \
  "$pack_home/.codex/skills" \
  "$pack_home/.gemini/config/skills" \
  "$pack_home/.dsh/skills"; do
  [[ -L "$target/thermo-nuclear-code-quality-review" ]]
  [[ -L "$target/sim-use" ]]
  [[ -L "$target/autoreview" ]]
  [[ -L "$target/ui-research" ]]
  [[ ! -e "$target/unrelated" ]]
  [[ -L "$target/fixture-skill" ]]
  [[ -L "$target/removed-skill" ]]
  [[ -L "$target/code-simplifier" ]]
  grep -q '^model: opus$' "$target/code-simplifier/SKILL.md"
  [[ ! -e "$target/old-skill" ]]
done

# Pi scans ~/.agents/skills itself. The pack must not create duplicate native
# aliases, and it cleans aliases left by older versions of the updater.
for skill in \
  thermo-nuclear-code-quality-review \
  sim-use \
  autoreview \
  ui-research \
  fixture-skill \
  code-simplifier; do
  [[ ! -e "$pack_home/.pi/agent/skills/$skill" ]]
  [[ ! -L "$pack_home/.pi/agent/skills/$skill" ]]
done
dry_run_output="$("$update_command" --dry-run)"
printf '%s\n' "$dry_run_output" | grep -q 'LCU (amontlabs/lcu)'
printf '%s\n' "$dry_run_output" | grep -q 'update-lcu'

# LCU updater: offline checks for missing binary, update/prune, failure
# propagation, invalid config, and unconditional Codex exclusion.
lcu_missing_home="$tmp_dir/lcu-missing-home"
mkdir -p "$lcu_missing_home"
lcu_missing_output="$(
  HOME="$lcu_missing_home" \
  PATH="/usr/bin:/bin" \
    "$repo_root/updaters/update-lcu"
)"
printf '%s\n' "$lcu_missing_output" | grep -qi 'skipping'

lcu_home="$tmp_dir/lcu-home"
lcu_bin_dir="$lcu_home/.local/share/lcu/current/bin"
lcu_log="$tmp_dir/lcu.log"
mkdir -p "$lcu_bin_dir"
cat >"$lcu_bin_dir/lcu" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$lcu_log"
if [[ "\${1:-}" == "--version" ]]; then
  printf 'lcu 0.18.1\n'
  exit 0
fi
if [[ "\${1:-}" == "update" ]]; then
  exit "\${FAKE_LCU_UPDATE_STATUS:-0}"
fi
exit 0
EOF
chmod +x "$lcu_bin_dir/lcu"

: >"$lcu_log"
HOME="$lcu_home" "$repo_root/updaters/update-lcu" >/dev/null
grep -Fxq 'update --yes' "$lcu_log"
grep -Fxq 'prune --keep 2 --yes' "$lcu_log"
if grep -q '^setup ' "$lcu_log"; then
  echo 'Default LCU update unexpectedly invoked setup.' >&2
  exit 1
fi

: >"$lcu_log"
lcu_fail_status=0
HOME="$lcu_home" FAKE_LCU_UPDATE_STATUS=7 \
  "$repo_root/updaters/update-lcu" >/dev/null 2>&1 || lcu_fail_status=$?
[[ "$lcu_fail_status" -eq 7 ]]
grep -Fxq 'update --yes' "$lcu_log"
if grep -q '^prune ' "$lcu_log" || grep -q '^setup ' "$lcu_log"; then
  echo 'Failed LCU update must not run prune or setup.' >&2
  exit 1
fi

: >"$lcu_log"
HOME="$lcu_home" LCU_UPDATE=off "$repo_root/updaters/update-lcu" >/dev/null
[[ ! -s "$lcu_log" ]]

for invalid_case in 'LCU_UPDATE=bogus' 'LCU_PRUNE_KEEP=bogus' 'LCU_AGENTS=all'; do
  : >"$lcu_log"
  invalid_status=0
  HOME="$lcu_home" env "$invalid_case" \
    "$repo_root/updaters/update-lcu" >/dev/null 2>&1 || invalid_status=$?
  if [[ "$invalid_status" -ne 2 ]]; then
    printf 'Expected exit 2 for %s, got %d\n' "$invalid_case" "$invalid_status" >&2
    exit 1
  fi
  if [[ -s "$lcu_log" ]]; then
    printf 'Invalid config %s must not invoke lcu.\n' "$invalid_case" >&2
    exit 1
  fi
done

: >"$lcu_log"
HOME="$lcu_home" LCU_PRUNE_KEEP=off "$repo_root/updaters/update-lcu" >/dev/null
grep -Fxq 'update --yes' "$lcu_log"
if grep -q '^prune ' "$lcu_log"; then
  echo 'LCU_PRUNE_KEEP=off must not invoke prune.' >&2
  exit 1
fi

mkdir -p \
  "$lcu_home/.codex" \
  "$lcu_home/.claude" \
  "$lcu_home/.pi/agent" \
  "$lcu_home/.gemini/config" \
  "$lcu_home/.dsh"

: >"$lcu_log"
HOME="$lcu_home" LCU_AGENTS=auto "$repo_root/updaters/update-lcu" >/dev/null
grep -Fxq 'setup --agent claude-code --agent pi --agent antigravity --agent dsh --yes --allow-missing' "$lcu_log"
if grep -Eq '^setup .*(codex|--agent auto|--agent all)' "$lcu_log"; then
  echo 'LCU_AGENTS=auto must exclude codex and expand auto.' >&2
  exit 1
fi

: >"$lcu_log"
HOME="$lcu_home" LCU_AGENTS='codex antigravity claude pi' \
  "$repo_root/updaters/update-lcu" >/dev/null
grep -Fxq 'setup --agent antigravity --agent claude-code --agent pi --yes --allow-missing' "$lcu_log"
if grep -q '^setup .*codex' "$lcu_log"; then
  echo 'Explicit LCU_AGENTS must skip codex.' >&2
  exit 1
fi

: >"$lcu_log"
HOME="$lcu_home" LCU_AGENTS='codex' "$repo_root/updaters/update-lcu" >/dev/null
if grep -q '^setup ' "$lcu_log"; then
  echo 'LCU_AGENTS=codex must not invoke setup.' >&2
  exit 1
fi

update_emil_fixture() {
  HOME="$pack_home" EMIL_SKILLS_REPO_URL="$emil_repo" "$repo_root/updaters/update-ui-research"
}
echo 'version two' >"$emil_repo/skills/ui-research/SKILL.md"
git -C "$emil_repo" commit -qam update
update_emil_fixture >/dev/null
emil_skill="$pack_home/.codex/skills/ui-research/SKILL.md"
grep -q 'version two' "$emil_skill"
git -C "$emil_repo" rm -qr skills/ui-research
git -C "$emil_repo" commit -qm remove
if update_emil_fixture >/dev/null 2>&1; then
  echo "Missing upstream ui-research should fail" >&2
  exit 1
fi
grep -q 'version two' "$emil_skill"

# Skills removed upstream are removed from every target, while an unmanaged
# same-name symlink is preserved. A failed fetch must not reuse stale FETCH_HEAD
# and report success.
user_removed_skill="$pack_home/user-skills/removed-skill"
mkdir -p "$user_removed_skill"
cp "$matt_repo/skills/engineering/removed-skill/SKILL.md" "$user_removed_skill/SKILL.md"
rm "$pack_home/.claude/skills/removed-skill"
ln -s "$user_removed_skill" "$pack_home/.claude/skills/removed-skill"
git -C "$matt_repo" rm -qr skills/engineering/removed-skill
git -C "$matt_repo" commit -qm remove-skill
HOME="$pack_home" \
MATTPOCOCK_SKILLS_REPO_URL="$matt_repo" \
  "$repo_root/updaters/update-mattpocock-skills" >/dev/null
for target in \
  "$pack_home/.agents/skills" \
  "$pack_home/.codex/skills" \
  "$pack_home/.gemini/config/skills" \
  "$pack_home/.dsh/skills"; do
  if [[ -L "$target/removed-skill" ]]; then
    printf 'Removed upstream skill left a stale managed link: %s\n' "$target/removed-skill" >&2
    exit 1
  fi
done
[[ "$(readlink "$pack_home/.claude/skills/removed-skill")" == "$user_removed_skill" ]]
failed_fetch_status=0
HOME="$pack_home" \
AGENT_SKILLS_TARGETS="$pack_home/.agents/skills" \
MATTPOCOCK_SKILLS_REPO_URL="$fixture_root/missing-matt-repository" \
  "$repo_root/updaters/update-mattpocock-skills" >/dev/null 2>&1 || failed_fetch_status=$?
if [[ "$failed_fetch_status" -eq 0 ]]; then
  echo 'Matt updater reported success after its fetch failed.' >&2
  exit 1
fi

# A nonblank DSH_HOME replaces the default DSH root, and ~/ expands like dsh.
custom_dsh_home="$pack_home/custom-dsh-home"
mkdir -p "$custom_dsh_home"
custom_targets="$(
  HOME="$pack_home" DSH_HOME='~/custom-dsh-home' bash -c '
    source "$1/lib/common.sh"
    agent_skill_targets
  ' _ "$repo_root"
)"
printf '%s\n' "$custom_targets" | grep -Fxq "$custom_dsh_home/skills"
if printf '%s\n' "$custom_targets" | grep -Fxq "$pack_home/.dsh/skills"; then
  echo 'Default DSH target remained active beside a custom DSH_HOME.' >&2
  exit 1
fi

# Reinstalling with --no-schedule must not break an already-installed
# LaunchAgent by deleting the executable referenced by its plist.
HOME="$pack_home" \
  "$pack_home/.local/libexec/agent-skills-updater/bin/install-launch-agent" \
  --hour 7 \
  --minute 5 \
  --update-command "$update_command" \
  --no-load \
  --no-test-notification >/dev/null
HOME="$pack_home" "$repo_root/install.sh" --no-schedule --no-update >/dev/null
scheduled_program="$pack_home/.local/libexec/agent-skills-updater/run-scheduled-update"
if [[ ! -x "$scheduled_program" ]]; then
  printf 'Reinstall deleted the LaunchAgent executable: %s\n' "$scheduled_program" >&2
  exit 1
fi
[[ -x "$update_command" ]]

if grep -R -E -n \
  --exclude='test.sh' \
  --exclude='.git' \
  --exclude-dir='.git' \
  '/Users/|BEGIN (RSA |OPENSSH )?PRIVATE KEY|gh[opsu]_[A-Za-z0-9]' \
  "$repo_root"; then
  echo 'Potential private path or secret found.' >&2
  exit 1
fi

printf 'All tests passed.\n'
