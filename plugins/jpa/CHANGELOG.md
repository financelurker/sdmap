<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_jpa` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The attribute converters of an entity's fields, named with `@Convert` or applied by themselves
  (`autoApply`), run when it is loaded, and before it is stored or updated.
- `associations` of an entity lists all its associations and element collections, also
  those that neither cascade nor load with it, and tells which are stored at the other
  end (`inverse`).
- An application and the JARs that only it bundles are analyzed as one, so that nothing
  depends on which class is in which JAR: super classes, listeners,
  embeddables, join tables and mapping files of one JAR reach the entities of the others.
- The warning `limit_exceeded` names the fields of an entity in embeddables nested
  more than four levels deep, whose columns are not known.
- `maps` links mark the key of a class, whether it is generated, and its
  version field, and name the text stored for each constant of an enum mapped
  with `@Enumerated(STRING)`, from annotations and XML mapping files.
- `maps` links say which fields a save writes only to a new record or only to
  one that exists, or never (`written_on`), from `insertable` and `updatable` of a
  column, `@Immutable`, and `insert`, `update` and `mutable` of Hibernate's
  mapping files.
- `own_delete` of an entity: a delete may leave its row where it is, by
  `@SQLDelete`, `@SoftDelete` or `<sql-delete>` in an XML mapping file.
- `shape` on tables, for viewers.
- The attribute `stored_as` of the classes whose objects JPA stores:
  `entity`, or `embedded` for an embeddable or a class that a field
  embeds, also where only XML mapping files say so.

- The analyzer reports its progress over the artifacts through `progress`
  in its input, and over the entities of each through `nested`, for the
  progress bars of `sdmap run`; its result does not depend on it.

- A relation's `targetEntity` (`target-entity` in `orm.xml`) names the
  entity it joins, for its join column, references and join tables.
- The named queries of `orm.xml` outside the entities: on the artifact
  (attribute `jpa.named_queries`).

- Entity mappings in Hibernate's XML mapping files (all `*.hbm.xml` of
  the classpath, by name), as the annotations would map them
  (`SdmapJpa.HbmMapping`): `<class>` with `<subclass>`, `<joined-subclass>`
  and `<union-subclass>`, `<discriminator>`, `<join>`, `<query>` and
  `<sql-query>`; ids and composite ids, properties, versions, timestamps,
  `<many-to-one>`, `<component>` and the collections (`<set>`, `<bag>`,
  `<idbag>`, `<list>`, `<map>`, `<array>`) with their keys, indexes and
  `<one-to-many>`, `<many-to-many>` or element tables. As in Hibernate,
  only the properties a file names are mapped, by property access unless
  `default-access` says `field`; an `inverse` collection maps nothing.
  JPA's `orm.xml` wins for a class that both map. A file that cannot be
  read gives the warning `mapping_file_unreadable`.

- Entity mappings in JPA's XML mapping files (`META-INF/orm.xml` and the
  `<mapping-file>`s of `persistence.xml`), as the annotations would map
  them (`SdmapJpa.OrmMapping`): `<entity>`, `<mapped-superclass>` and
  `<embeddable>` with `access`, `<table>`, `<secondary-table>`,
  `<inheritance>`, discriminator, `<attribute-override>` and named
  queries; and in `<attributes>` ids, basics, versions, relations,
  element collections, embedded and transient attributes with their
  columns, join columns, join, collection, order and map key tables and
  columns. The XML wins over the annotations; `metadata-complete` and
  `<xml-mapping-metadata-complete/>` make them not count. The schema of a
  file is the default of its tables, the persistence unit's default schema
  the default where the configuration sets none. A class that only the
  XML maps is an entity too; the analyzer applies to a map with an entity
  or a bundled JPA API or provider (Jakarta or `javax` Persistence,
  Hibernate, EclipseLink, OpenJPA). A file that maps a class the artifact does
  not have gives the warning `mapping_class_unknown`.

- The default schema of the configuration
  (`spring.jpa.properties.hibernate.default_schema`): tables without a
  schema of their own are in it, as Hibernate creates them. This changes
  the names and ids of the tables of such applications.
- Property access (`SdmapJpa.Access`): with `@Access(PROPERTY)` on the
  class or `@Id` on a getter, the getters are the entity's fields
  (`getName()` → `name`), also for subclasses; `@Access` on a single
  field or getter overrides it.
- `@SecondaryTable(s)`: a `maps` link and a table with the id and the
  fields whose `@Column(table)` names it.
- `@OrderColumn` and `@MapKeyColumn`: a column in the table of the
  collection (`<field>_ORDER`, `<field>_KEY` without a name).

- JPA's XML mapping files (`META-INF/orm.xml` and the `<mapping-file>`s
  of `persistence.xml`): default entity listeners run first for every
  entity unless `@ExcludeDefaultListeners` or
  `<exclude-default-listeners/>` excludes them; `<entity-listeners>` of
  an entity or mapped super class replaces its `@EntityListeners`;
  `<exclude-superclass-listeners/>` and callback methods named in XML
  count like the annotations (`SdmapJpa.OrmXml`). A file that cannot be
  read gives the warning `mapping_file_unreadable`.

- Hibernate Envers' tables: for each table of an audited entity an audit
  table (`<table>_AUD`, or the prefix and suffix that
  `spring.jpa.properties.org.hibernate.envers.audit_table_prefix` and
  `…audit_table_suffix` set) and `REVINFO`, which the Envers component
  `writes`: an audit table with `entities`, the entities it audits.

- Lifecycle callbacks as cross-cutting behaviour (`SdmapJpa.Callbacks`):
  callback methods of an entity and its super classes, the callback
  methods of its `@EntityListeners` (with `@ExcludeSuperclassListeners`),
  Spring Data's `AuditingEntityListener` (component
  `aspect spring_data audit`) and Hibernate Envers' `@Audited` (component
  `aspect hibernate_envers audit`) give `intercepts` links with
  `mechanism: callback`, their events and JPA's order to each concrete
  entity. An unknown listener gives the warning `listener_not_found`.

- To-many fields: `@ManyToMany` and `@OneToMany` without `mappedBy` map to
  their join table (`@JoinTable`, else Spring Boot's or Hibernate's
  implicit name) with its join and inverse join columns, and the table
  references both entities' tables; `@OneToMany` with `@JoinColumn` maps to
  the foreign key column in the target's table; `@ElementCollection` maps
  to its collection table (`@CollectionTable`, else the implicit name)
  with the owner's id and the values. These links carry
  `collection: true`. Inverse sides map nothing.
- Named queries: the attribute `jpa` of an entity lists its
  `named_queries` (`@NamedQuery`, `@NamedNativeQuery` with `native: true`,
  `@NamedStoredProcedureQuery` with `procedure`), sorted by name.
- Entities of a module: the tables of an artifact that applications bundle
  as a library (such as a JAR of entities in a Spring Boot application)
  are created in, and mapped to, the namespace of each such application,
  below its artifact, so that a module's entities and the application's
  repositories meet at the same tables.
- Inheritance and embedded objects: super classes that are entities or
  `@MappedSuperclass` pass on their fields (`declared_in` on the `maps`
  link), `@AttributeOverride(s)` rename columns, and the root's
  `@Inheritance` decides the tables (`SINGLE_TABLE` with a
  `discriminator`, `JOINED` with a link to each table, `TABLE_PER_CLASS`).
  `@Embedded`, `@EmbeddedId` and `@Embeddable` fields map their fields by
  path (`price.amount`); an embedded id is the primary key.
- `maps` links carry `fields`: each mapped field of the entity and its
  column (for a to-one relation, its join column), sorted by field.
- Analyzer `jpa`: links JPA entities (Jakarta and `javax` Persistence) to
  their tables with `maps` and creates the tables that no earlier analyzer
  found. Table and column names follow the physical naming strategy from
  the application's configuration, the option `naming`, or the platform's
  default.

### Changed

- A table is named without its schema (`orders` instead of `shop.orders`),
  as the specification asks of the name of a contract. The key, the id
  and the attributes `contract` and `sql` hold the schema as before.
- A JAR of entities that an application holds without Maven coordinates,
  as a Gradle build makes it, is a module of that application: its tables
  are tables of the application (`SdmapSql.homes/2` goes by the content
  of the JAR too). Before, they stood in a namespace of the module's own.
- Renamed the Mix application `sdm_jpa` to `sdmap_jpa` and its modules from
  `SdmJpa` to `SdmapJpa`.

### Fixed

- Code that the analyzer fails on leaves out only the control flow of its method, with the
  error `unreadable_code`. It ended the analyzer.
- Super classes of an entity are followed at any depth.
- An artifact without a JAR in the snapshot, such as a Maven module that
  was not built, no longer makes the analyzer report an unreadable JAR.
- An entity names its associations that cascade, remove orphans or load
  with it (`fetch`)
  (`associations` of the attribute `jpa`), from annotations on fields and
  getters, in embeddables, Hibernate's `@Cascade` and `orm.xml`.
- `orm.xml` and the files that `persistence.xml` names are found where
  Spring Boot's plugins put them, in `META-INF` at the root of the JAR.
- With `metadata-complete` in `orm.xml`, callback annotations on the
  methods of the class no longer count.

- The inverse side of a `@OneToOne` (`mappedBy`) no longer gets a join
  column and a reference in its entity's table; the foreign key is in the
  other entity's table.

- The tables of a module are named with the physical naming strategy of
  the applications that bundle it: the one they all configure, else
  Spring Boot's `snake` if only Spring Boot applications bundle it
  (before, the module's own packaging decided, so Shopizer's tables kept
  `PRODUCT` where Spring Boot creates `product`). This changes the names
  and ids of such tables.

- A field with Hibernate's `@Formula` no longer gets a column.
- The values of an `@ElementCollection` of a map have the map's value
  type, not `java.util.Map`.
