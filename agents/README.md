<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: Apache-2.0
-->

# SDM for coding agents

Material that lets coding agents (Claude Code, Codex, Cursor, GitHub
Copilot and others) use [`sdm query`](../cli/README.md#commands) in a
project that SDM maps. Licensed under [Apache-2.0](LICENSES/Apache-2.0.txt),
unlike the rest of SDM, so that you may copy it into any repository,
including closed-source ones.

| File | Use |
|---|---|
| [`skills/sdm/SKILL.md`](skills/sdm/SKILL.md) | An [Agent Skill](https://agentskills.io): agents load its short description at start and the instructions only when a task needs them |
| [`AGENTS.md`](AGENTS.md) | A short section for a project's `AGENTS.md` (or `CLAUDE.md`), always in the agent's context |

Use one or both: the skill costs almost nothing until it is used; the
`AGENTS.md` section is always loaded, but makes sure the agent knows SDM
exists.

## Installing the skill

Copy the folder `skills/sdm` (it must keep the name `sdm`) into the skills
folder your agent reads, in the project or in your home directory, for
example:

| Agent | Project | User |
|---|---|---|
| Claude Code | `.claude/skills/sdm/` | `~/.claude/skills/sdm/` |
| GitHub Copilot in VS Code | `.github/skills/sdm/` | `~/.copilot/skills/sdm/` |

Other agents (Codex, Cursor and more) read skills from folders of their
own. Folder names differ between agents and change over time; check your
agent's documentation for where it reads skills.

The skill only runs `sdm`; it needs the `sdm` command on the `PATH`, either
the escript or the shell function from [`cli/shell/sdm.sh`](../cli/shell/sdm.sh),
which runs the container image.

## Installing the AGENTS.md section

Copy the section below the comment in [`AGENTS.md`](AGENTS.md) into the
project's `AGENTS.md`. If the project marks its sources `internal` and
agents may see that level, say so there, for example: "Use
`--max-visibility internal`."
