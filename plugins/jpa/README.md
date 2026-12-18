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
| `maps` | The entity class → each table its objects are stored in (`dataset`, technology `sql`, in the application's namespace like the `flyway` tables), with `fields` (inherited ones with `declared_in`, embedded ones by path) and, in a hierarchy with a discriminator, `discriminator`; `collection: true` on a link of a to-many field (join, collection or target table) |
| `dataset` | A table that `flyway` did not find: columns of the mapped fields (`@Column`, `@JoinColumn` of `@ManyToOne`/`@OneToOne`; not static, transient or `@Transient` fields, nor collections), primary key from `@Id` or the fields of an `@EmbeddedId`, the discriminator column of a single-table hierarchy, references to the tables of related entities; attribute `jpa` with its `entities` |
| Layer `jpa`, attribute `jpa` | On the entity class: `entity` (its name), `table`, and `named_queries`: each `@NamedQuery` (`name`, `query`), `@NamedNativeQuery` (also `native: true`) and `@NamedStoredProcedureQuery` (`name`, `procedure`), sorted by name |

Inherited fields come from super classes of the artifact that are
entities or `@MappedSuperclass`; `@AttributeOverride(s)` on a class
renames their columns. The root entity's `@Inheritance` decides the
tables:

| Strategy | Tables of a class |
|---|---|
| `SINGLE_TABLE` (default) | the root's table, with the discriminator column (`@DiscriminatorColumn`, else `DTYPE`) and value (`@DiscriminatorValue`, else the entity name) |
| `JOINED` | its own table for the fields it declares, joined by the id, and the table of each entity above it |
| `TABLE_PER_CLASS` | its own table with all fields; an abstract class has none |

An `@Embedded` or `@EmbeddedId` field, or one whose type is an
`@Embeddable`, stands for the embeddable's fields (`price.amount`), renamed
by the field's `@AttributeOverride(s)`.

To-many fields map to more tables; the inverse side (`mappedBy`) maps
nothing:

| Field | Table and columns |
|---|---|
| `@ManyToMany`, `@OneToMany` | the join table of `@JoinTable` (`name`, `schema`, the first of `joinColumns` and `inverseJoinColumns`), else the owner's table and the field (`snake`, Spring Boot) or the owner's and the target's table (`standard`, Hibernate), joined by `<entity>_<id>` and `<field>_<target id>`; its primary key is both columns |
| `@OneToMany` with `@JoinColumn` | the foreign key column in the target's table |
| `@ElementCollection` | the table of `@CollectionTable`, else the owner's table and the field (`snake`) or the entity and the field (`standard`), with the owner's id and the values (the field's column, or the fields of an embeddable) |

The tables of a module, an artifact that other artifacts of the map bundle
as a library (same Maven group, artifact and version, such as a JAR of
entities in `BOOT-INF/lib` of a Spring Boot application), belong to the
applications that bundle it: they are created below each application's
artifact, in its namespace, and the module's entities map to them. A
module that no artifact of the map bundles keeps its own tables.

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
