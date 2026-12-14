<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `file`

A file or directory outside the artifact that the program loads its
configuration from, such as `/etc/shop/extra.yml` or a Kubernetes secret
mounted at `/etc/secrets/`. Concept: `configuration`; contract type:
`config_source`. See
[Requirements on the environment](../data-model.md#requirements-on-the-environment).

**Namespace:** the application that the environment serves, such as
the value of `spring.application.name`, or `null` if it is not known.

**Address:** the path as written, without a prefix such as `file:`,
`optional:` or `configtree:`, after `${…}` placeholders are resolved by
the rules for [configuration values](../data-model.md#configuration-values);
a placeholder that cannot be resolved stays as written.

**Attribute `file`:** `path`, the address; `config_tree`, `true` for a
directory with one file per key (Spring Boot's `configtree:`).
