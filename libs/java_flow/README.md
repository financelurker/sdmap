<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Java flow library (`sdmap_java_flow`)

Tells where a value in Java code comes from, for the Software
Documentation Map analyzers of technologies used from Java. An analyzer
names a call and one of its arguments; the library follows that argument
back through the code:

- objects created in the method, also one of several (`ok ? a : b`);
- what a called method returns;
- fields, and collections in fields;
- lambdas and method references, with the values they capture;
- parameters, to the methods that pass them: 20 levels up (texts: any number), also through
  an interface or a super class and in other JARs of the map.

`SdmapJavaFlow` reads what the [`jar` analyzer](../../plugins/jar/) recorded in the
`control_flow` of the methods. Nothing is executed.

```elixir
flow = SdmapJavaFlow.context(classes, callers)
SdmapJavaFlow.sites(flow, method, call, 0)
#=> [%{method: place, line: 42, class: "com.x.OrderPlaced", sure: true}]
```

Each site is a place where the object is passed: the method, the line of
its call, the class of the object (`nil` if the code does not tell) and
whether that is sure.

`SdmapJavaFlow.Types` tells the super types, sub-types, annotations and
methods of each type.

`SdmapJavaFlow.Constraints` tells which of the application's own
validation rules (`ConstraintValidator`) check the parameters and the
result of a method or an object with `@Valid`, however deep, and which of
them surely do.

`SdmapJavaFlow.Reaching` tells whether a method makes a call on an object
that it is given (always, possibly or never), and at which nodes, in each
method that the object gets into.

`SdmapJavaFlow.Unchanged` tells whether an object is, at a node of a
method, still the one that the method got, or whether a node before or
after it may change it.

`SdmapJavaFlow.Injection` tells which beans Spring puts into a field or a
parameter: by type, name, `@Qualifier`, `@Primary` and type arguments, and beside one with a
condition the one that arrives without it (`SdmapJavaFlow.Conditions`).

`SdmapJavaFlow.Queues` finds the queues over which threads hand objects to
each other: which methods put something in, and which work with what is taken.
It finds in the same way who works with the messages of a client such as a
`KafkaConsumer` (`clients/3`).

`SdmapJavaFlow.Changes` finds where methods change the fields of objects
that a given kind of call returned, such as entities that JPA loaded: in the
method itself and in each one that it hands the object to.

`SdmapJavaFlow.Texts` follows texts in the same ways, such as a URL, a
statement or a path, and puts together the parts that other methods
decide. It reads them from the class files, since the map keeps no long
constants. It also tells whether a method that hands a text on surely gets
to the call that takes it.

`SdmapJavaFlow.Together` tells which JARs of a map may run in one JVM: an
application with what it bundles, and all if one belongs to no application.

`SdmapJavaFlow.EnumConstants` tells what the constants of an enum are created with,
and so what their fields hold.
