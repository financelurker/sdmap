<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# JPA plugin (`sdmap_jpa`)

Links the JPA entities of a Java application to the database tables they
map. It builds on the `jar` analyzer and reads the annotations it
recorded; the application's configuration files are read through
[`sdmap_spring_config`](../../libs/spring_config/). Nothing is executed.

| Plugin | Type | Does |
|---|---|---|
| `SdmapJpa.Analyzer` | analyzer `jpa` (requires `jar`, runs after `flyway`) | Links each entity to its table with `maps`; creates the tables no earlier analyzer found |

It applies to an artifact with a class annotated with `@Entity`
(`jakarta.persistence` or `javax.persistence`).

| Element or link | From |
|---|---|
| `maps` | The entity class → each table its objects are stored in (`dataset`, technology `sql`, in the application's namespace like the `flyway` tables), with `fields` (inherited ones with `declared_in`, embedded ones by path) and, in a hierarchy with a discriminator, `discriminator`; `collection: true` on a link of a to-many field (join, collection or target table) |
| `dataset` | A table that `flyway` did not find: columns of the mapped fields (`@Column`, `@JoinColumn` of `@ManyToOne`/`@OneToOne`; not the inverse side of a `@OneToOne` (`mappedBy`), static, transient or `@Transient` fields, nor collections), primary key from `@Id` or the fields of an `@EmbeddedId`, the discriminator column of a single-table hierarchy, references to the tables of related entities; attribute `jpa` with its `entities` |
| Layer `jpa`, attribute `jpa` | On the entity class: `entity` (its name), `table`, and `named_queries`: each `@NamedQuery` (`name`, `query`), `@NamedNativeQuery` (also `native: true`) and `@NamedStoredProcedureQuery` (`name`, `procedure`), sorted by name; and `associations`: each association and element collection, with `field`, `target`, `cascade`, `orphan_removal`, `fetch` (`EAGER`, absent if it is loaded when needed) and `inverse` (`mappedBy`), from annotations on fields or getters, in embeddables, Hibernate's `@Cascade` and `orm.xml`. On the artifact: `named_queries` of the XML mapping files outside the entities |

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
as a library (the same content, or the same Maven group, artifact and
version, such as a JAR of entities in `BOOT-INF/lib` of a Spring Boot
application), belong to the
applications that bundle it: they are created below each application's
artifact, in its namespace, and the module's entities map to them. A
module that no artifact of the map bundles keeps its own tables.

An application and the JARs that only it bundles are analyzed as one: a super
class, listener, embeddable or mapping file of one JAR counts for the entities
of the others.

Table names come from `@Table(name, schema)`, else from the entity's name
(`@Entity(name)`, else the simple class name). A table without a schema of
its own (also a join, collection or secondary table) is in the default
schema of the application's configuration
(`spring.jpa.properties.hibernate.default_schema`, default profile), if
it sets one. Names and schemas go through the physical naming strategy,
chosen in this order:

1. `spring.jpa.hibernate.naming.physical-strategy` in the application's
   configuration (default profile): Hibernate's
   `CamelCaseToUnderscoresNamingStrategy` and Spring Boot's
   `SpringPhysicalNamingStrategy` are `snake`,
   `PhysicalNamingStrategyStandardImpl` is `standard`; another class is
   reported (`unknown_naming_strategy`) and skipped; for a module, the
   strategy that all applications bundling it configure
2. the option `naming` (`snake` or `standard`)
3. `snake` for an artifact packaged by Spring Boot, or a module that only
   Spring Boot applications bundle, else `standard` (Hibernate's default)

`snake` puts `_` between a lower-case letter and an upper-case letter that
is followed by a lower-case one, and lower-cases the result
(`OrderAudit` → `order_audit`). Names in quotes or backticks stay as
written.

```json
{"analyzers": [{"type": "jpa", "options": {"naming": "standard"}}]}
```

The state of an entity is in its fields, or in its properties (getters)
if `@Access(PROPERTY)` is on the class or `@Id` is on a getter (JPA's
access type; a class that says neither takes its super class's): then
`getName()` is the field `name`, with the getter's annotations.
`@Access` on a single field or getter puts it in the other place.

More of the mapping:

| Annotation | Effect |
|---|---|
| `@SecondaryTable(s)` | another table of the entity, with its id (`pkJoinColumns`, else the id's column) and the fields whose `@Column(table)` names it |
| `@OrderColumn`, `@MapKeyColumn` | a column in the table of the collection (`name`, else `<field>_ORDER`, `<field>_KEY`) |
| Hibernate's `@Formula` | no column: the value is computed when the entity loads |

## Lifecycle callbacks

Code that JPA runs at an event in the life of an entity's objects is
cross-cutting behaviour: an `intercepts` link with `mechanism: callback`
from the code to each concrete entity it runs for. A class stands for its
objects here, not for its methods.

| Code | Link |
|---|---|
| A method of the entity or of a super class (entity or `@MappedSuperclass`) with `@PrePersist`, `@PostPersist`, `@PreUpdate`, `@PostUpdate`, `@PreRemove`, `@PostRemove` or `@PostLoad`, unless a nearer class overrides it | `binding: annotation` |
| Such a method of a listener class of `@EntityListeners` on the entity or a super class, unless `@ExcludeSuperclassListeners` on a nearer class excludes it | `binding: registration` |
| The converter of a field, named with `@Convert` or applied by itself (`autoApply`) | `convertToEntityAttribute` at `load`, `after_returning`; `convertToDatabaseColumn` at `persist` and `update`, `before`; `binding: registration` |
| Spring Data's `AuditingEntityListener` as a listener | from the component `aspect spring_data audit`, `persist` and `update`, `before`, `binding: registration` |
| `@Audited` (Hibernate Envers) on the entity or a super class | from the component `aspect hibernate_envers audit`, `persist`, `remove` and `update`, `after_returning`, `binding: annotation` |

`event` is `persist`, `update`, `remove` or `load`, or a sorted list for
code that runs at several. `phase` is `before` for `Pre` and
`after_returning` for `Post` callbacks, and `around` for a method with
both. `order` is the order JPA fixes: listeners first, most general class
first, then callback methods, most general class first; Envers has none.
What a converter reads comes before them, what it stores after them.
A listener class that is not in the artifact and not known is reported
(`listener_not_found`). Default listeners of `orm.xml` are not read.

```sh
sdmap query aspects unit:io.sdmap.cb.Order
```

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
