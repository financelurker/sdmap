<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `jvm_property`

A Java system property, as set with `-Dname=value`. Concept:
`configuration`; contract type: `config_source`. See
[Requirements on the environment](../data-model.md#requirements-on-the-environment).

**Namespace:** the application that the environment serves, such as
the value of `spring.application.name`, or `null` if it is not known.

**Address:** the property's name, as written in the code or
configuration (`spring.datasource.url`).

**Attribute `jvm_property`:** `name`, the address.

Its `stereotypes` are `["system property"]`, as viewers call it.
