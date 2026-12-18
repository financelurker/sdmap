<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Spring plugin (`sdm_spring`)

Adds what a Spring (Boot) application offers to the outside, and Spring's
view of its classes, to the map. It builds on the `jar` analyzer: it reads
the classes, methods and annotations that analyzer found, and reads files
inside the JAR through [`sdm_java_archive`](../../libs/java_archive/).
Nothing in the JAR is executed or loaded.

| Plugin | Type | Does |
|---|---|---|
| `SdmSpring.Analyzer` | analyzer `spring` (requires `jar`) | Finds beans, HTTP endpoints, configuration keys, database tables, templates, scheduled jobs and other files; links handlers, injection, configuration reads and rendered templates; marks Spring classes and methods |

What it finds:

| Element or link | From |
|---|---|
| `operation` (technology `http`), `exposes` | `@Controller`/`@RestController` classes with `@RequestMapping`, `@GetMapping`, `@PostMapping`, `@PutMapping`, `@DeleteMapping`, `@PatchMapping`; in a WAR, beans declared in Spring XML with a URL path as name (`ANY`); all prefixed with the servlet path from `web.xml`. JAX-RS resources (`javax.ws.rs`, `jakarta.ws.rs`): `@Path` on the class or its interfaces with `@GET`, `@POST`, `@PUT`, `@DELETE`, `@PATCH`, `@HEAD`, `@OPTIONS`, prefixed with the only `@ApplicationPath`. Functional routes (heuristic, `exposes` with `heuristic: true`): `route(GET("/path"), handler::method)`, `.andRoute(...)` and `route().GET("/path", handler::method)` in methods returning a `RouterFunction` (Spring MVC and WebFlux) |
| `config_property`, `reads_config` | Keys (never values) in `application.properties`, `application-<profile>.properties` and their YAML forms (`.yml`, `.yaml`), also in `config/`; `@Value("${...}")`, `@ConfigurationProperties`, `${...}` in Spring XML bean definitions |
| `dataset` (technology `sql`), one per table | `CREATE TABLE` in `schema.sql` and `schema-<platform>.sql` files (H2, MySQL/MariaDB, PostgreSQL) |
| `template` | Files below `templates/`; in a WAR, the JSPs of the web application (`.jsp`, `.jspx`, `.jspf`), named by the view resolvers in Spring XML (`InternalResourceViewResolver`, `UrlBasedViewResolver`, `<mvc:jsp>`) |
| `channel` (technology `kafka`, `amqp` or `jms`), `listens` | `@KafkaListener` (`topics`), `@RabbitListener` (`queues`), `@JmsListener` (`destination`) on methods, or on classes with `@KafkaHandler`/`@RabbitHandler` methods; names as written |
| `channel` (technology `spring_event`, namespace: the application), `publishes`, `listens` | Spring application events, one channel per event class. `publishEvent` on an `ApplicationEventPublisher` or an application context publishes its argument's class: exact for `new Event(...)`, a heuristic (`heuristic: true`) for the declared type of a value from a call, field, variable or parameter; a listener that returns an event (or an array, `Collection`, `List` or `Set` of events) publishes it; a listener of `PayloadApplicationEvent<X>` listens to `X`. `@EventListener` (`classes`/`value`, else the parameter), `@TransactionalEventListener` (`phase`), Spring Modulith's `@ApplicationModuleListener` and `ApplicationListener.onApplicationEvent` listen (for `SmartApplicationListener` and `GenericApplicationListener`: to the classes that `supportsEventType` names as `X.class`, a heuristic), also on the channels of published subclasses; `listens` carries `synchronous: true` unless the listener is transactional or `@Async`, and the `condition` as written. Warning `unresolved_event_type` where the event class is not known |
| `operation` (technology `http`, namespace: the service if it is a plain name), `requests` | Methods of `@FeignClient` interfaces with Spring MVC mappings; service from `name`, `value` or `url`, paths from `path`, the interface's `@RequestMapping` and the method |
| `operation` (technology `http`, namespace: the host of the URL), `requests` | `RestTemplate`, `RestClient` and `WebClient` calls and `@HttpExchange` interfaces; a relative URL is joined to the class's base URL (`baseUrl`, `create`, `rootUri`). For the clients, the URL is what the code assembles: constants, concatenation, `StringBuilder`, `String.format`, `UriComponentsBuilder`; a value computed at run time becomes `{}`, a field its `@Value` expression, a field or getter of a `@ConfigurationProperties` class its key, and a URL passed in as a parameter is looked up in the callers (up to 3 levels). These requests are heuristic (`heuristic: true`); the interfaces' are exact. Warning `unresolved_url` where a URL has no constant part |
| `reads`, `writes` (to `dataset`), `requests` (to `operation`, technology `sql`) | Spring Data repositories (entity from `generic_interfaces`, also through base interfaces of the map that bind it, by their `type_parameters`, up to five levels; `@NoRepositoryBean` interfaces and bases whose entity is a type variable are no repositories; tables from the `jpa` analyzer's `maps` links, without join and collection tables): derived query methods (`find…`/`count…`/`exists…` read, `save…`/`delete…` write), `@Query` (JPQL entity names or native table names; `@Modifying` writes), `@Procedure`, and calls of inherited methods (`save`, `findById` …) from the calling method; `SimpleJdbcCall.withFunctionName`/`withProcedureName`; SQL constants of `JdbcTemplate`, `NamedParameterJdbcTemplate` and `JdbcClient` (heuristic, `heuristic: true`); JPA's `EntityManager`, Hibernate's `Session` and Spring's `HibernateTemplate` (`SdmSpring.EntityManager`): query constants of `createQuery`, `createNativeQuery`, `find` and `bulkUpdate` (heuristic), named queries and named stored procedures by the entities' `jpa.named_queries`, `createStoredProcedureQuery`, the class constant of `find`, `getReference`, `get`, `load` and Criteria's `from`, `createCriteriaUpdate` and `createCriteriaDelete`, and the argument's type for `persist`, `merge`, `remove`, `save`, `update`, `delete` … (heuristic unless created with `new`). Generic DAOs and services (`SdmSpring.Daos`): a caller of a method of `GenericDao<T>` or `EntityService<K, E>` whose entity the class does not know (`em.find(type, id)`, `em.persist(entity)`, `repository.save(entity)`) reads and writes the tables of the entity that the receiver's subclass binds, also through an interface the subclass implements (heuristic). Methods of repository fragments (`…Custom` with `…Impl`) are read by their code, not by their names. Links go to tables of the map (from `flyway`, `jpa` or `schema.sql`); a routine the map does not know gets an `operation`. Warning `unsupported_data_store` for a repository of another store than JPA (MongoDB, Elasticsearch, Cassandra, Neo4j, Redis, R2DBC, Spring Data JDBC …, by its interface or its entity's annotation), which gets no links; warning `unresolved_entity` for a JPA repository whose entity maps to no table while other entities do |
| `operation` (technology `grpc`), `exposes`, `requests` | [Spring gRPC](https://docs.spring.io/spring-grpc/reference/) (also in Spring Boot 4), on top of what the `grpc_java` analyzer records: methods of `@GrpcService` classes and of other beans that implement a gRPC service `expose` it, in the namespace `spring.application.name`. Calls of stubs that `@ImportGrpcClients` imports (`types`, `value`, `basePackages`, `basePackageClasses`, or the package of the annotated class) on its `target` channel (default `default`) and of stubs that a class builds on `GrpcChannelFactory.createChannel("name")` (heuristic) `request` it; the namespace is the host of `spring.grpc.client.channel.<name>.target` (or `spring.grpc.client.channels.<name>.address`), per profile. A method that `grpc_java` already linked to the same gRPC method, and classes of grpc-spring (`net.devh`) or LogNet, get no link here. Each service class gets a gRPC service `component` (`framework: "grpc"`, stereotype `grpc_service`) that represents the class's bean. The [setup](../../spec/docs/data-model.md#setup) of gRPC holds the `server` (port of `spring.grpc.server.port`, default 9090) and a `channel` per channel name (configured `target`, `namespace`), with the configuration without a profile, and an `interceptor` for each class or `@Bean` method annotated `@GlobalServerInterceptor` or `@GlobalClientInterceptor` (`intercepts`, `global: true`, every Spring gRPC service or channel) and each class that `@GrpcService(interceptors = …)` names (`intercepts` that service), with `order` from `@Order` |
| `trigger` (technology `schedule`, one per schedule), `handles` | `@Scheduled` and `@Schedules` |
| `resource_file` | All other files below the classpath root; in a WAR also the files outside `WEB-INF/classes/`, `WEB-INF/lib/` and `META-INF/`, keyed by `/` and their path in the WAR |
| `reads_resource`; `dataset` (technology `file`), `reads`, `writes` | Spring's `Resource`: a method that reads (`getInputStream`, `getContentAsString`, `getContentAsByteArray`, `readableChannel`, `getResources` with a pattern) or writes (`getOutputStream`, `writableChannel`) a resource. Its location comes from `new ClassPathResource`, `new FileSystemResource`, `ResourceLoader.getResource`, a `@Value` field, a `@ConfigurationProperties` getter or the callers; `classpath:` (and no prefix) links with `reads_resource` to the matching resource files, `file:` gives a file `dataset` shared with the `java_io` analyzer through [`sdm_files`](../../libs/files/). Heuristic, with the source `lines`; a resource whose location is not known is left out |
| `trigger` (technology `file`), `handles` | Spring Integration file inbound adapters: Java DSL `Files.inboundAdapter` (with `patternFilter`), `FileReadingMessageSource.setDirectory` (with `SimplePatternFileListFilter`), XML `int-file:inbound-channel-adapter` (`directory`, `filename-pattern`). The folder is the trigger's address, its file name patterns `file.patterns`. The code started `handles` it (`heuristic: true`): the `@ServiceActivator` (and `@Transformer`, `@Splitter`, `@Router`, `@Filter`) methods of the adapter's channel, and in the Java DSL the lambdas and method references of the flow, other than those that configure it |
| `component` `aspect spring transaction` (group `aspects`), `intercepts` | Declarative transactions as [cross-cutting behaviour](../../spec/docs/data-model.md#cross-cutting-behaviour) (`SdmSpring.Aspects`): Spring's `@Transactional`, `jakarta.transaction.Transactional` and `javax.transaction.Transactional`, also as a meta-annotation of the artifact's own annotations, on a method, its class or a super class, the method of an interface or super class, or an interface, nearest first. Only on beans (stereotypes, Spring XML, classes returned by `@Bean` methods) and only where the proxy reaches: a class proxy (`proxyTargetClass`, or Spring Boot unless `spring.aop.proxy-target-class=false`) reaches public methods, from Spring 6 also protected and package-private ones, never final or static ones; a JDK proxy reaches the methods of the class's interfaces (a class without one gets a class proxy; `proxyTargetClass` on any switch of the shared auto-proxy creator makes class proxies); `mode = ASPECTJ` weaves (`mechanism: weaving`) public methods and annotated ones of any visibility. A link goes to the class if every method it reaches is transactional through the class's own annotation alike, else to each transactional method, with `phase: around`, `binding: annotation`, `order` from `@EnableTransactionManagement`, and the attribute `transaction` (`propagation`, `isolation`, `read_only`, `timeout`, `rollback_for`, `no_rollback_for`, `manager`). Transactions are on with `@EnableTransactionManagement`, or in Spring Boot with a bundled `spring-tx`, unless `TransactionAutoConfiguration` is excluded; a switch on a class with `@Profile` or `@Conditional…` makes the links heuristic. Inherited methods of Spring Data JPA repositories that the map holds are transactional without annotation (`implicit: true`; read-only unless they write). Warning `aspect_not_enabled` for a bean with the annotation while transactions are off. Not yet: XML `<tx:advice>`, reactive transactions |
| `component` `aspect spring <concern>` (group `aspects`), `intercepts` | The other declarative cross-cutting behaviour, by the same rules of beans, lookup and proxies as transactions, each with its switch and settings: `async` (`@Async`; `@EnableAsync`; `executor`), `caching` (Spring's `@Cacheable`, `@CachePut`, `@CacheEvict`, `@Caching` with `@CacheConfig`'s cache names, JSR-107's `@CacheResult`, `@CachePut`, `@CacheRemove`, `@CacheRemoveAll`; `@EnableCaching`; `operation`, `cache`, and for a single operation `key`, `condition`, `unless`; `all_entries`), `retry` (Spring Retry's `@Retryable` with the class's `@Recover` methods, `@EnableRetry`, `max_attempts`, `retry_for`, `no_retry_for`, `recover`; Spring 7's `@Retryable`, `@EnableResilientMethods`, `max_retries`), `rate_limit` (Spring 7's `@ConcurrencyLimit`; `@EnableResilientMethods`; `limit`), `security` (`@PreAuthorize`, `@PostAuthorize`, `@PreFilter`, `@PostFilter`, `@Secured`, JSR-250's `@RolesAllowed`, `@PermitAll`, `@DenyAll`, each looked up on its own; `@EnableMethodSecurity` with `prePostEnabled`, `securedEnabled`, `jsr250Enabled`, or `@EnableGlobalMethodSecurity`; rules as text; `phase` `before`, `after_returning` for post annotations only, `around` for both), `validation` (`@Validated` on the class, for methods with a constraint on a parameter or the return value, not on `@ConfigurationProperties` classes; Spring Boot with Hibernate Validator, or a `@Bean` of `MethodValidationPostProcessor`; `groups`, `parameters`, `return_value`). `order` from the switch's `order`. Warning `aspect_not_enabled` per class and annotation whose switch is off. Not yet: Spring AOP `@Aspect` classes, XML configuration, Resilience4j |
| `intercepts` (`mechanism: pipeline`) | Spring Web round HTTP endpoints (`SdmSpring.WebAspects`), from the method that runs: servlet filters (`doFilter`, `doFilterInternal`; `around`) mapped by a Spring Boot filter bean (every request, `binding: global`), a `FilterRegistrationBean` (`addUrlPatterns`, `setUrlPatterns`, `setOrder`, `setEnabled(false)`), `@WebFilter` (WAR or `@ServletComponentScan`) or `web.xml` (URL patterns, or the `DispatcherServlet` by name); handler interceptors registered in `WebMvcConfigurer.addInterceptors` (`preHandle` `before`, `postHandle` `after_returning`, `afterCompletion` `after`; `addPathPatterns`, `excludePathPatterns`, `order`), for Spring MVC endpoints only; `@ExceptionHandler` methods of `@ControllerAdvice`/`@RestControllerAdvice` (`after_throwing` to the controllers in scope by `basePackages`, `assignableTypes`, `annotations` …) and of controllers themselves, with `error_handling` (`exceptions`, `status`); `ResponseBodyAdvice`/`RequestBodyAdvice` (heuristic); WebFlux `WebFilter` beans in a reactive application. Patterns are matched with `SdmSpec.Pattern` (servlet `/x/*` as `/x/**`, `*.do` as `/**/*.do`); a pattern that meets an endpoint without covering it, an exclude pattern that only meets it, and a filter with `shouldNotFilter` give heuristic links. Registrations are read from the bytecode; warnings `unresolved_interceptor` and `unresolved_pattern` where the code computes them. Not yet: `Ordered.getOrder()`, filters of functional routes |
| `intercepts` (`mechanism: pipeline`, `side: in`) | Spring Security's URL rules (`SdmSpring.SecurityRules`), from the interceptor `aspect spring security` (named `Security`, shared with method security) to each HTTP endpoint, `before`: the rules of `@Bean` methods that return a `SecurityFilterChain` (with the lambdas they pass; `securityMatcher`, `authorizeHttpRequests`, `requestMatchers`, `anyRequest`), of `WebSecurityConfigurerAdapter.configure(HttpSecurity)` (`antMatcher`, `authorizeRequests`, `antMatchers`, `mvcMatchers`) and, in a reactive application, of a `SecurityWebFilterChain` (`authorizeExchange`, `pathMatchers`, `anyExchange`), read from the bytecode in order; the first chain by `@Order` and its first rule that cover the endpoint decide (`binding: pattern` with the pattern as written, or `global` for `anyRequest`; `order` of the chain). Settings under `security`: `access` (`permit_all`, `deny_all`, `authenticated`, `has_role`, `has_any_authority` …, `custom` for `access(…)`), `roles`, `authorities`, `rule`, `method`, `chain` (with several chains), `candidates` (the other rules, and ignored paths, that may apply instead, in Spring's order). Paths of `web.ignoring()` get no link; Spring Boot with `spring-security-web` and no chain of its own gets the default chain (`authenticated`, `default: true`). A rule that only meets an endpoint, chains without distinct `@Order` and rules after a computed matcher (warning `unresolved_pattern`) give heuristic links. Not read: CSRF, CORS, login and session settings |
| `component`, `represents` | Each class with a stereotype (a bean; custom stereotype annotations excepted): a component with `framework` `spring` and its `stereotypes`, which represents the class. In a view with shadowing, the bean stands for its class (see the spec's "Representation and views") |
| `injects` | Constructor, `@Autowired`/`@Inject`/`@Resource` and `@Bean` parameter injection between the artifact's own classes; references between beans in Spring XML |
| `renders` (heuristic) | A template's view name as a string constant in a controller method or in a method of a URL handler bean from Spring XML |
| Layer `spring`, attribute `spring` | Stereotypes of classes (`@Component`, `@Service`, `@Repository`, `@Controller`, `@Configuration`, Spring Data repositories, ...) and roles of methods (`handler`, `listener`, `client`, `scheduled`, `bean`) |

The artifact's own annotations that carry a Spring annotation (custom
stereotypes) count as that annotation. Of Spring's own composed
annotations, `@AutoConfiguration`, `@SpringBootConfiguration` and
`@TestConfiguration` count as `@Configuration`; `@Named` (JSR-330, `jakarta`
and `javax`), `@ManagedBean` (JSR-250), `@JsonComponent`,
`@JacksonComponent` and `@TestComponent` count as `@Component`; the
`@GrpcService` annotations of Spring gRPC and grpc-spring (`net.devh`)
and LogNet's `@GRpcService` count as `@Service`.

On the artifact, the attribute `spring` counts the bundled Spring
libraries and the Spring classes. Only the artifact's own classes are
analyzed (`BOOT-INF/classes/`, `WEB-INF/classes/` or the root of a plain
JAR), not those of bundled libraries. If Spring is bundled but the
artifact has no beans of its own besides the application class and no
endpoints, as in multi-module builds whose code sits in module JARs below
`BOOT-INF/lib/`, the analyzer warns (`no_own_spring_beans`) and names the
bundled libraries of the artifact's own Maven group.

Mappings are inherited from the artifact's own interfaces and super
classes, as Spring does it, for example from interfaces generated from an
OpenAPI description. If such an interface or base class lives in a module
JAR whose map is bundled with `sdm_map` (`"include": "bundle"`), the
analyzer finds it there too, and also injections of the module's beans.

In a WAR without Spring Boot, the analyzer reads `WEB-INF/web.xml`: the
URL pattern of the only `DispatcherServlet` mapping (such as `/app/*`)
prefixes all endpoints, and the Spring XML files that the contexts load
(`contextConfigLocation`, or Spring's defaults, and their `<import>`s)
declare beans. XML is read with OTP's `xmerl_sax_parser`; a file that
declares entities is skipped with a warning, and external DTDs are never
loaded.

Not covered yet: beans created only at runtime (auto-configuration,
conditions), and files outside the classpath root of a WAR.

The analyzer starts on its own after `jar` when the JAR shows Spring: a
Spring Boot version in its manifest, a bundled Spring library, or a class
with an annotation from `org.springframework`. To set its options or to
keep it from running:

```json
{"analyzers": [{"type": "spring", "enabled": false}]}
```

It runs after `flyway`, `jpa` and `grpc_java`, if they run, and uses
their results.

The analyzer accepts the options `max_entries`, `max_entry_size`,
`max_total_size` and `max_ratio`, as the `jar` analyzer does.

## Tests

The tests use the sample app of the JAR plugin
(`plugins/jar/test/fixtures/sample-app/`) and that plugin's golden file as
the `jar` analyzer's result, since plugins do not depend on each other.
After a change, update this plugin's golden file with
`SDM_UPDATE_GOLDEN=1 mix test` and review its diff.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
