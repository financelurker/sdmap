<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `env`

An environment variable of the process. Concept: `configuration`;
contract type: `config_source`. See
[Requirements on the environment](../data-model.md#requirements-on-the-environment).

**Namespace:** the application that the environment serves, such as
the value of `spring.application.name`, or `null` if it is not known.

**Address:** the variable's name, as the program looks it up. For a
Spring Boot key, the name follows Spring's relaxed binding: `.` and `[`
become `_`, `]` and `-` are removed, and letters are upper case
(`spring.datasource.url` gives `SPRING_DATASOURCE_URL`,
`my.list[0].name` gives `MY_LIST_0_NAME`).

**Attribute `env`:** `name`, the address.
