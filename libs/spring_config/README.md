<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Spring configuration reader (`sdmap_spring_config`)

Reads the configuration of a Spring (Boot) application, shared by the
Software Documentation Map plugins such as `spring` and `jpa`:

| Module | Does |
|---|---|
| `SdmapSpringConfig` | Spring's conventions: which files hold configuration (`application[-profile].properties/.yml/.yaml`, also in `config/`), the keys of `${…}` placeholders and of `@ConfigurationProperties` fields |
| `SdmapSpringConfig.Values` | The values of the configuration files per profile, by the specification's rules for configuration values; secret keys keep only their shape. Also reads those of an archive, and gives the namespace of the application |
| `SdmapSpringConfig.Kafka` | The Kafka cluster that a setting or text with bootstrap servers names |
| `SdmapSpringConfig.Yaml` | A tolerant reader of the YAML subset used in configuration files |

It uses the `.properties` reader of [`sdmap_java_archive`](../java_archive/).
The input is untrusted: nothing is executed, and the readers never raise.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
