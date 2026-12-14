<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `argument`

A named command-line argument of the program, such as Spring Boot's
`--name=value`. Concept: `configuration`; contract type: `config_source`.
See [Requirements on the environment](../data-model.md#requirements-on-the-environment).

**Namespace:** the application that the environment serves, such as
the value of `spring.application.name`, or `null` if it is not known.

**Address:** the argument's name without leading dashes
(`spring.datasource.url` for `--spring.datasource.url=…`).

**Attribute `argument`:** `name`, the address.
