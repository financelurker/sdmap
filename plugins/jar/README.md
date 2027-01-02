<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# JAR plugin (`sdmap_jar`)

Reads a built Java artifact (JAR, Spring Boot JAR, WAR or EAR) and turns
it into the Java structure of the map. Of an EAR it lists the modules
(`.war`, `.jar`, `.rar` at its top level) and the JARs in `lib/` as
libraries; their code is described by their own maps (see `plugins/map_references`). Nothing in the JAR is executed or loaded; it
is only parsed.

| Plugin | Type | Does |
|---|---|---|
| `SdmapJar.Connector` | connector `jar` | Delivers the file at `options.path` as item `artifact`, with revision `sha256:<digest>`; analyzers read the files in it by their names in the JAR (`file_reader/1`) |
| `SdmapJar.Analyzer` | analyzer `jar` | Finds the artifact, bundled libraries, packages, classes, methods, `calls` (ranked by `order`), `references`, aspects woven by AspectJ (`intercepts`) and the other files the artifact ships (`resource_file`) |

Example source in a project configuration; the analyzer `jar` starts on
its own when there is a source of type `jar`:

```json
{
  "sources": [
    {"id": "app", "type": "jar", "mode": "pinned", "revision": "sha256:…",
     "options": {"path": "target/app.jar"}}
  ]
}
```

The analyzer accepts the options `max_entries`, `max_entry_size`,
`max_total_size` and `max_ratio`, which tighten or relax the limits that
protect against oversized archives and decompression bombs (see
`SdmapJavaArchive.Zip` in `libs/java_archive`).

Every file of the artifact besides its classes is a `resource_file`, keyed
by its path below the classpath root (`BOOT-INF/classes/`,
`WEB-INF/classes/` or the root of a plain JAR); in a WAR also the files
outside `WEB-INF/classes/`, `WEB-INF/lib/` and `META-INF/`, keyed by `/`
and their path in the WAR. Its `path` is the entry's name in the JAR, by
which analyzers of file contents, such as `html`, read it through the
connector, so they need to know nothing about JARs. Maven metadata, the
manifest and the files of bundled libraries are left out, and an EAR has
none.

A class that the compiler of AspectJ wove aspects into is read as it was
before: the class file keeps that state, unless it was compiled with
`-XnotReweavable`. The advice round a method becomes an `intercepts` link
with `mechanism: weaving` (`SdmapJar.Woven`), heuristic where a test in the
code decides (`if()`, `cflow()`), with `order` from the outside in where a
method has several. Advice at a place within a method (`call`, `get`,
`set`, `handler`) becomes a link that names the steps of the control flow it
runs at (`scope.nodes`). The aspect must be a class of the artifact;
otherwise its advice stays a call at that place, for `@Around` with the
methods of the compiler that show what it may skip.

`META-INF/aop.xml` names aspects that AspectJ weaves while classes load
(`SdmapJar.LoadTime`). Their pointcuts are checked against all methods of
the classes that the file includes, and against the calls, new objects,
fields and exception handlers within them (`scope.nodes`). The links are heuristic, because only
the start command (`-javaagent`) tells whether weaving is on, unless the
application has `@EnableLoadTimeWeaving`. Advice at places that are no step
of a method (`staticinitialization`, `lock`) is not linked; a warning names
it.

Each method with code gets the attribute `control_flow`: its control flow
read from the bytecode, as a graph in the terms of a UML activity (calls,
object creation, reads and writes of fields, decisions with their
conditions where they can be named, loops, exception regions; see the
[data model](../../spec/docs/data-model.md#control-flow)). It makes the map
larger; the option `"control_flow": false` leaves it out. It has at most
5,000 steps; the warning `truncated_control_flow` names each method that
has more. The warning `unknown_caller` names a class of a type of a library
that SDMap does not know, whose methods have an effect that nothing in the code
calls. The attribute
`steps` marks what Java writes as several nodes: the calls that walk the
elements of a loop (`iteration`), the null check that `javac` adds
before a method reference (`mechanics`), the calls that create an
object one attribute after the other (`creation`): a builder, setters on
a new object, a constructor that stores its arguments, or a copy; and the
operators of a stream, `forEach` and `removeIf` of a collection
(`chain`).

## Calls that the bytecode does not name

A library calls back: `executor.execute(new Task())` runs `Task.run()`,
though the method that hands the task over names no `run`. Where the
control flow of a method shows that it hands an object of a class of the
source to code outside it (one that it creates, or `this`, as an
argument typed with a library type other than `Object`, or as the object
a library method is called on), the method gets a `calls` link with
`handed: true` to each method of the object that the code there may
call: the ones that override or implement a method of a library type, by
what the bundled libraries declare (`SdmapJar.LibraryTypes`), and those
that reflection may find (`SdmapJar.Handed`; see the
[data model](../../spec/docs/data-model.md#objects-handed-to-code-outside-the-map)).
Whether the library calls them is not known, so readers count what lies
behind such a link as possible. An object that reaches the library
through a field, a parameter or the result of a call is not followed.

A class may keep lambdas, method references and objects of the source in
a field and call them later: `handlers.get(key).accept(event)` names
`Consumer.accept`, not what `handlers.put(key, this::first)` or
`handlers.put(key, new Audit())` puts there. Where a method calls a
method of a library type on a field, also of another object such as the
constant of an enum, on what calls on the field give, or on what a method
of the source returns, it gets `calls` links to what the code of the
source keeps there and implements the method: written to the field, added
to its collection (`add`, `put`, …), in a collection built in place
(`Map.of(…)`), or passed by a caller for a parameter that a method of the
class stores there (`SdmapJar.Kept`), or injected by Spring: what the
`@Bean` method of a `Runnable` returns, chosen by the rules of
`SdmapJavaFlow.Injection` (`SdmapJar.Injected`). One is a plain call; of several,
each link has `handed: true`, since the code does not tell which one
runs. A key that the code names picks one of them (`handlers.get("first")`, the
constant of an enum), and for one that a caller gives the node says what each
`picks` (`SdmapJar.Keyed`). `handed: true` has also a link to what a method hands to a lambda
(`tasks.forEach(t -> t.run())`), or passes to a method of the source that
calls it (`run(new Task())`).

Another class may register the code: `bus.add(this::first)` leads to the
field of the bus over the methods that hand it on, over a super class, and over
an interface with up to four implementations. Not followed are an element
of an array (`listeners.toArray(…)`), the elements of a list of an interface of the
source that Spring injects, and a reference to a method that no class of the
source has.

## An application of several modules

List every module JAR as a `jar` source of one map; the
[`maven`](../maven/) connector does so for the built modules of a Maven
project. An application and the JARs that only it bundles are analyzed as
one, as if all classes were in one JAR; each class stays in the source of its
JAR. A JAR that has a class that the application or another of these JARs
has too is analyzed on its own, as the order of the classpath decides which
one runs, and so is a JAR that several applications or none bundle.
Then the analyzer joins the results over the classes of all sources
(`SdmapJar.Across`):

- A call that names a class of another source gets its `calls` link to
  the method there, resolved as the JVM resolves it and with `dispatch`
  as inside one JAR. That includes the getters and setters of the model
  classes of another module.
- A method that a class inherits from a class of another source is the
  method declared there, not an inherited method without code.
- A method that overrides or implements a method of another source gets
  its `overrides` or `implements` link.
- An object of a class of another source, or of one that extends such a
  class, that a method hands to a thread, an executor or another library
  leads to the methods that run (`new Mail().start()` with `Mail extends
  Step` and `Step extends Thread` of another module), beside the method where
  a thread starts them.

A class that several sources hold counts for the first source by id. A
map with one `jar` source is analyzed as before.

## Test fixture

`test/fixtures/sample-app/` holds a small Spring-style app, a bundled
library, and `sample-app.jar` built from them. The Spring annotations in
`stubs/` are placeholders with the real names, so no Spring code is needed.
Rebuild or verify the JAR with JDK 21:

```sh
test/fixtures/sample-app/build.sh          # rebuild
test/fixtures/sample-app/build.sh --check  # compare with a fresh build
```

After a change to the analyzer, update the golden file with
`SDMAP_UPDATE_GOLDEN=1 mix test` and review its diff.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
