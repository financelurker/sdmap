<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `schedule`

Code started by a clock, such as a cron expression or a fixed rate.
Concept: `trigger`; contract type: `trigger`.

**Namespace:** `null`: a schedule is local to the program that runs it.

**Address:** the parts of the schedule that are set, each as its name, a
space and its value, joined by `, ` in this order: `cron`, `zone`,
`fixed_rate`, `fixed_delay`, `initial_delay`, `time_unit` (`unspecified` if none is set); such as
`cron 0 0 * * *, zone UTC` or `fixed_rate 5000`. Values are written as in
the code. Code that runs on the same schedule handles the same trigger.

**Attribute `schedule`:** `cron`, `zone`, `fixed_rate`, `fixed_delay`,
`initial_delay`, `time_unit`, as set in the code.
