<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: Apache-2.0
-->

# SDMap for coding agents

Material that lets coding agents (Claude Code, Codex, Cursor, GitHub
Copilot and others) use [`sdmap query`](../cli/README.md#commands) in a
project that SDMap maps. Licensed under [Apache-2.0](LICENSES/Apache-2.0.txt),
unlike the rest of SDMap, so that you may copy it into any repository,
including closed-source ones.

| File | Use |
|---|---|
| [`skills/sdmap/SKILL.md`](skills/sdmap/SKILL.md) | An [Agent Skill](https://agentskills.io): agents load its short description at start and the instructions only when a task needs them |
| [`AGENTS.md`](AGENTS.md) | A short section for a project's `AGENTS.md` (or `CLAUDE.md`), always in the agent's context |

Use one or both: the skill costs almost nothing until it is used; the
`AGENTS.md` section is always loaded, but makes sure the agent knows SDMap
exists.

## Installing the skill

Copy the folder `skills/sdmap` (it must keep the name `sdmap`) into the skills
folder your agent reads, in the project or in your home directory, for
example:

| Agent | Project | User |
|---|---|---|
| Claude Code | `.claude/skills/sdmap/` | `~/.claude/skills/sdmap/` |
| GitHub Copilot in VS Code | `.github/skills/sdmap/` | `~/.copilot/skills/sdmap/` |

Other agents (Codex, Cursor and more) read skills from folders of their
own. Folder names differ between agents and change over time; check your
agent's documentation for where it reads skills.

The skill only runs `sdmap`; it needs the `sdmap` command on the `PATH`, either
the release (`bin/sdmap`) or the shell function from [`cli/shell/sdmap.sh`](../cli/shell/sdmap.sh),
which runs the container image.

## Installing the AGENTS.md section

Copy the section below the comment in [`AGENTS.md`](AGENTS.md) into the
project's `AGENTS.md`.
