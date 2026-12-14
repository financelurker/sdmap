<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# JPA plugin (`sdm_jpa`)

Links the JPA entities of a Java application to the database tables they
map. It builds on the `jar` analyzer and reads the annotations it
recorded; the application's configuration files are read through
[`sdm_spring_config`](../../libs/spring_config/). Nothing is executed.

| Plugin | Type | Does |
|---|---|---|
| `SdmJpa.Analyzer` | analyzer `jpa` (requires `jar`, runs after `flyway`) | Links each entity to its table with `maps`; creates the tables no earlier analyzer found |

It applies to an artifact with a class annotated with `@Entity`
(`jakarta.persistence` or `javax.persistence`).

| Element or link | From |
|---|---|
| `maps` | The entity class → its table (`dataset`, technology `sql`, in the application's namespace like the `flyway` tables) |
| `dataset` | A table that `flyway` did not find: columns of the mapped fields (`@Column`, `@JoinColumn` of `@ManyToOne`/`@OneToOne`; not static, transient or `@Transient` fields, nor collections), primary key from `@Id`, references to the tables of related entities; attribute `jpa` with its `entities` |
| Layer `jpa`, attribute `jpa` | On the entity class: `entity` (its name) and `table` |

Table names come from `@Table(name, schema)`, else from the entity's name
(`@Entity(name)`, else the simple class name). Both go through the physical
naming strategy, chosen in this order:

1. `spring.jpa.hibernate.naming.physical-strategy` in the application's
   configuration (default profile): Hibernate's
   `CamelCaseToUnderscoresNamingStrategy` and Spring Boot's
   `SpringPhysicalNamingStrategy` are `snake`,
   `PhysicalNamingStrategyStandardImpl` is `standard`; another class is
   reported (`unknown_naming_strategy`) and skipped
2. the option `naming` (`snake` or `standard`)
3. `snake` for an artifact packaged by Spring Boot, else `standard`
   (Hibernate's default)

`snake` puts `_` between a lower-case letter and an upper-case letter that
is followed by a lower-case one, and lower-cases the result
(`OrderAudit` → `order_audit`). Names in quotes or backticks stay as
written.

```json
{"analyzers": [{"type": "jpa", "options": {"naming": "standard"}}]}
```

Properties accessed through getters (`@Id` on a method) are not read yet.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
