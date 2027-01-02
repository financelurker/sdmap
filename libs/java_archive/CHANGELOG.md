<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_java_archive` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapJavaArchive.Enhanced.loading/2` finds the methods that EclipseLink and Hibernate add to the
  classes of entities to load their fields, by the interface of the class, the name and missing
  line numbers.
- `SdmapJavaArchive.Transactions.whole?/1` tells whether a call marks all of a transaction to be
  rolled back.
- `SdmapJavaArchive.ClassFile.declares/1`: the methods that a class file declares, without their
  code, and `SdmapJavaArchive.Hierarchy.new/4` with what library types declare, so that `handed/3`
  gives only what a library may call. What serializes an object may call its `writeReplace`.
- `SdmapJavaArchive.ClassFile.above/1`: what a class extends and implements whose file is broken
  behind that.
- `SdmapJavaArchive.Quiet` tells which calls surely throw nothing.
- `SdmapJavaArchive.Hierarchy.more_below?/2`: whether a class that could not be read may be below
  a type. Only then a call on the type may run a method that is not known.
- `Unreadable` runs a step over all classes so that code it fails on costs only the control
  flow of that method: it finds the method and cuts it. Timeouts and a lack of memory still end the step.
- `SdmapJavaArchive.Concurrent.one_thread?/1`: whether code makes an executor with one thread.
- `SdmapJavaArchive.Callbacks.default/1` tells which method a call reaches of a class that
  does not have the called one itself, because the interface of the library calls it.
- `SdmapJavaArchive.Hierarchy.objects/2`: the classes that may have objects of a type.
- `SdmapJavaArchive.Asked` tells what `instanceof` asks of the object in a parameter.
- A class that is the key of a map keeps its name among the values of the call.
- `SdmapJavaArchive.Passed.arriving/2`: which facts about parameters methods hand down to
  others, over what a super class has and what implements an interface (`way/3`, `called/2`).
- `SdmapJavaArchive.Concurrent` knows the threads of a chain of Reactor (`subscribeOn`,
  `publishOn`, `delayElement` and others), what its schedulers, `completeAsync` and
  `SubmissionPublisher` start, and an executor of the source that wraps its task before it
  starts it. `runs?/2`: whether an executor or scheduler surely runs what it gets.
- `SdmapJavaArchive.Concurrent.apart?/1`: whether a node of a `control_flow` runs what it gets in
  a thread of its own.
- The edges of a decision on a parameter or a field of `this` say for which constants the code
  goes that way (`given`), where `when` cannot say what holds of the value from then on.
- `SdmapJavaArchive.ControlFlow` tells which questions code asks on the way to a value that it
  returns (`by_way`), so a caller of `isPaid()` knows what the answer means. It reads
  questions by `==`, `equals`, `Objects.equals` and `switch`, also about numbers and texts, and
  which call only wraps a value (`same_as`).
- `SdmapJavaArchive.TextFlow.substitute/2`: a value with what a call passes in place of the
  parameters, moved from `SdmapJavaFlow.Texts`.
- `SdmapJavaArchive.Implied` knows that a sorted collection made of another one compares its
  elements, and that `convert` of Spring's `ConversionService` runs the converters to the class
  asked for. It gives the methods with an effect that only a library of which nothing is
  known may call (`:called_back`), and tells whether a call has an effect (`effect?/1`).
- `SdmapJavaArchive.Lasting`: whether a list, a map or another object of the JDK still holds
  what it got when the code goes on to use it, and `SdmapJavaArchive.Overwritten`: which
  lambdas a variable loses unread. `Conditional`, which takes the whole control flow now, and
  `Objects` ask the first.
- `SdmapJavaArchive.Callbacks.awaits?/2`: whether a call returns only after the function that it
  gets has run. `runs?/2` knows the calls of Spring Retry and Resilience4j that run what they get.
- `SdmapJavaArchive.Transactions.step/1`: whether a call begins, commits or rolls back a
  transaction of JDBC, JPA, JTA, Hibernate or Spring.
- `SdmapJavaArchive.TextFlow` keeps a call of a library with the object that it is made on,
  where the analyzer asks for it (`:of`).
- `SdmapJavaArchive.Applications` lets an analyzer look at an application and the JARs that
  only it bundles as one, and puts each new element into the JAR that it comes from. It was
  a part of the Spring plugin.
- `SdmapJavaArchive.Others` reads the classes of any JAR of a map, each JAR opened once.
- `SdmapJavaArchive.Publishers.passes?/1`: whether an operator of a `Mono` or `Flux` gives an
  element for each that it gets.
- `SdmapJavaArchive.Requests` reads the URL and the method of requests that builders put
  together: `java.net.http.HttpRequest`, `HttpURLConnection` and Spring's `RequestEntity`.
- `SdmapJavaArchive.Addresses` knows `URL`, `UriBuilder` and more methods of
  `UriComponentsBuilder` (`host`, `path`, `pathSegment`, `fromUri`).
- `SdmapJavaArchive.Addresses` knows the topic of a `TopicPartition`, and the elements of
  `Set.of` and `Collections.singleton`.
- `Holders.taken?/1` tells whether a call takes an object out of a queue.
- `SdmapJavaArchive.Callbacks` says which calls of libraries surely run a function
  that they get, and `SdmapJavaArchive.Publishers` which functions of a `Mono` or
  `Flux` do.
- `SdmapJavaArchive.Outside` says whether nothing is known about what a call of a
  library does outside the program.
- `SdmapJavaArchive.Zip.file_path/2` tells which entries are files of the application,
  `limits/1` reads the limits from the options of an analyzer, and `open/3` lists the
  entries or gives a diagnostic.
- `SdmapJavaArchive.Zip.classpath_root/1`: where the classes and resources of an
  application start in an archive, by its layout. Eight plugins had a copy each.
- `SdmapJavaArchive.Exceptions.lineage/2` gives a class and its super classes, also
  those of the exceptions of the JDK.

### Changed

- `SdmapJavaArchive.Endings.apply/4`, `SdmapJavaArchive.Implied.mark/4` and
  `SdmapJavaArchive.Quiet.mark/5` take what `SdmapJavaArchive.Hierarchy.overrides/1` gives, so
  that it is worked out once.
- The steps that follow exceptions, fields, collections and callbacks through the code
  (`Endings`, `Fields`, `Objects`, `Implied`) look at the classes on several cores, and once at
  each method instead of once for each question. What they do not change they no longer
  build anew, so that later steps share it. The result is the same.
- `SdmapJavaArchive.Conditional` asks two questions for `Optional`, collections, streams and
  the publishers of Reactor alike: is there an element (`Held`), and does something fetch it
  (`Fetched`)? It also tells which lambdas never run.
- `SdmapJavaArchive.Endings` keeps what each `throw` throws (`thrown`) in a control flow.
- `SdmapJavaArchive.Outside` no longer names opening a `URLConnection`: it is known which
  request the connection sends.
- `SdmapJavaArchive.Constants.only_final/1` no longer keeps comparisons with static
  fields of the JDK that hold a number, a date or the like, such as `Boolean.TRUE`,
  `BigDecimal.ZERO` or `Integer.TYPE`.
- `SdmapJavaArchive.Concurrent.read/3` and `SdmapJavaArchive.Passed.on/2` take the
  parameters that methods pass on, as the new `Passed.passing/1` gives them, so
  that several sources can be read together (`Concurrent.merge/3`, `more/2`,
  `again/3`). `SdmapJavaArchive.Hierarchy.super_classes/2` is public, and
  `handed?/2` says whether a library may call a method of an object at all.
- `SdmapJavaArchive.Zip` no longer counts the entries read before for each entry of
  an archive, so its time grows with the number of entries, not with its square.
- `SdmapJavaArchive.Conditional.lambdas/2` and `methods/2` count a function that a
  library gets as one that may not run, unless the library is known to run it. They
  take a function that says which nodes call a method of the source.
- `SdmapJavaArchive.TextFlow.scan/5` takes a function that says what a call of a
  library gives: an object that stands for the text it is created with, such as
  a statement, the object that the call is made on, or what the lambda gives that
  it is passed. The `lambdas` of the result have the `receiver` that a method
  reference runs on. The option `text_flow` of
  `SdmapJavaArchive.ClassFile.parse/2` takes `{enum?, gives}` instead of a
  function `enum?`.
- Conditions of the control flow name the object and the arguments of a call
  (`order.getCustomer().isActive()`, `StringUtils.isBlank(name)` instead of
  `isActive()`, `isBlank(…)`), the object of a field, references to methods and
  new objects. In a class compiled without the names of variables, a parameter
  is `arg1`, and another variable is the constant or the result of a call that
  it surely holds; most of its conditions had no text before. What is not known
  is `…`, and so is a string beside a value named like a secret.
- `SdmapJavaArchive.DataFlow.uses/6` also gives what loads of variables push.
- `SdmapJavaArchive.SourceLines` looks up the source line of an instruction in
  a sorted table, instead of a walk through all lines of the method for each
  node. `SdmapJavaArchive.Hierarchy` keeps what classes declare, not their
  code a second time. The results do not change.
- `SdmapJavaArchive.TextFlow` keeps that a value is an element of a list with
  several (`{:element, [{:list, values}]}`), so that a loop that takes them all
  is told apart from a value that is one of them.
- `SdmapJavaArchive.TextFlow` keeps the object that a field or result of an
  enum is read of (`{:of, value, part}`) and what a constant is created with
  (`{:new, constructor, arguments}`). The option `text_flow` of
  `ClassFile.parse/2` takes a function that names the enums.
- `SdmapJavaArchive.Implied` asks once for each method that code names, not
  once for each call, whether a call of it has an effect and what it runs. The
  result does not change.
- A control flow says as data what code asks of a value: `when` on the edges
  out of a decision that compares with `null` or a constant in a static
  field, `of` on the reads and writes of fields, and `same_as` and
  `throws_if` on `Optional.orElseThrow` and `Optional.get`.
- The texts of calls (`SdmapJavaArchive.Addresses`, `TextFlow`) have the topic
  that a Kafka `ProducerRecord` or a Spring `Message` names, by the header
  `kafka_topic` of `MessageBuilder`, `Map.of` or a `HashMap`.
- More decisions of a control flow have a `condition`: comparisons with
  `double` and `float` numbers, elements of arrays (`counts[i] > 3`), `i++`
  and `i--`, shifts, conversions (`(int) l > i`), a value that the condition
  assigns (`(n = read()) != -1`) and an `instanceof` with a pattern.
- A condition shows characters and truth values as such: `c == 'a'` instead
  of `c == 97`.
- `SdmapJavaArchive.Endings` keeps the calls that follow a call that always
  throws, with the edges to them in `returning`, since an aspect may catch
  the exception.

### Fixed

- A class is read also if a text in it has half of a surrogate pair, such as the ranges of
  characters in `CharMatcher` of Guava. It was skipped.
- An operator of `SdmapJavaArchive.Chains` may do something else with each of its arguments.
- A class that overrides `toString` or `getMessage` of a type of a library, with an effect, no
  longer ends the analysis.
- The content of a private collection is known also where a public method fills it, if only
  code of the application calls that (`SdmapJavaArchive.InSight`).
- `submitCompletable` of an executor of Spring surely runs its task, and a transaction the
  methods of a `TransactionSynchronization` (`SdmapJavaArchive.Callbacks.methods/1`).
- `future.get()` and `future.join()` on a task whose code always throws lead to their handler
  only, not to what comes after them.
- A callback of `exceptionally` surely runs where the code of the future always throws, and one
  of `thenRun` and the like never.
- A test for `null` names what the value may be (`when`) where up to 32 branches give it
  one. It was unknown past 6, as in a method that runs one of many commands.
- `SdmapJavaArchive.Paths` ends a loop that creates objects when it comes back to where
  it was: it took each round for something new, up to its limit of 50,000 steps, and
  then could miss the ways behind the loop. The controllers of Shopizer are read in 0.7 s
  of computing time instead of 17 s.
- In a `catch` and behind it, the values of calls (`on`, `from`), fields and returns are
  known: a handler starts with what the variables may hold where the code that it
  guards may fail, instead of with nothing, not even `this`.
- Of a very long method the calls after the first 10,000 instructions count, too, and
  so do copies and addresses after the first 1,000. Super classes are followed at
  any depth.
- `try { return a[i]; } catch (ArrayIndexOutOfBoundsException e) { … }`: the
  region in the control flow has the `return`, so that a way leads to the
  `catch`. It had no node before.
- `SdmapJavaArchive.Endings` drops a handler that nothing in its region
  leads to, such as `catch (IllegalArgumentException e)` around nothing but
  `throw new IllegalStateException()`, and the way of an `instanceof` that
  an object created in the method does not go.
- `SdmapJavaArchive.Later.only_on/2` tells which functions run only if an
  `Optional`, a map or an argument has a value, or none.
- `SdmapJavaArchive.Fields.mark/1` tells which field a read means where a
  class below hides it with one of the same name: `((Base) order).port` and
  `super.port`.
- A store to a static field, and a read whose value goes nowhere, run the
  static initializer of its class. It is that of the class that declares
  the field, not of one below that the code names.
- `method.invoke(target, args)` in the handler of a proxy calls on the
  target the methods that the code calls on the proxy.
- A `throw` leads past a `catch` that does nothing or only leaves a loop.
  Before, it led to the next `catch`. The `regions` of a control flow stand
  in the order in which Java looks for a handler.
- A switch has only the cases of its source. Before, `case 1` and `case 3`
  showed a `case 2` as well, which led where `default` leads.
- A loop that only an exception leads to starts with a `merge`, as any other.
- A condition with numbers that may be NaN says what the code does:
  `!(d < 2.0)` where it said `d >= 2.0`, which is not the same.

### Added

- `SdmapJavaArchive.Conditional` finds the lambdas and method references that
  may not run, since the code that gets them runs them only for a value or an
  element. `SdmapJavaArchive.Later.only_on/2` knows such calls of collections,
  maps and streams.
- `SdmapJavaArchive.Concurrent` finds the methods that start what they get,
  also through other methods, and marks the calls that pass them a lambda or a
  new object. It knows the futures of Guava and the asynchronous calls of
  gRPC stubs.
- `SdmapJavaArchive.Passed`: what holds for a parameter of a method also holds
  for the callers that pass theirs on.
- `ClassFile.throws/1`: the exceptions that the methods of a class declare.
- `SdmapJavaArchive.Weaving`, and `ClassFile.parse/2` with it: a class that
  the compiler of AspectJ wove aspects into is read as it was before, with
  the advice round each method in `woven`. The option `advice` decides
  which advice stands for the execution of a method.
- `SdmapJavaArchive.Concurrent` finds what a method starts in parallel and
  where it waits for it.
- `ClassFile.parse/2` gives in `woven` also the advice that the compiler of
  AspectJ put at a place within a method (`call`, `get`, `set`, `handler`,
  constructor calls), with the nodes of the control flow it runs at, and
  the method has its own code again there.
- `ClassFile.parse/2` with `join_points: true` gives the places within each
  method at which AspectJ can weave advice while the class loads.

### Removed

- `SdmapJavaArchive.Addresses.trace/4` and `default_trace_depth/0`:
  `SdmapJavaFlow.Texts` follows values through the map.

### Added

- `SdmapJavaArchive.Hooks`: which methods a call of the JDK runs on an
  object of a class that extends or implements one of its types, and
  `Hierarchy.base/2`, the library class that a class extends.
- `SdmapJavaArchive.Later`: which objects of the JDK only keep the
  functions that they get, and what runs these.
- `SdmapJavaArchive.Holders`: what the collections, maps, futures, queues
  and atomic references of the JDK hold, as one table.
  `SdmapJavaArchive.Objects` follows objects through all of them, through
  lambdas and method references (`future::complete`), and through methods
  that get or return the container and that only code in sight calls.
- `SdmapJavaArchive.Given`: what the methods of the JDK give to the
  functions that they get. `SdmapJavaArchive.Objects.mark/1` adds it to
  lambdas and method references as `receives`.
- `SdmapJavaArchive.Objects` follows what `complete` puts into a new
  `CompletableFuture`.
- `SdmapJavaArchive.TextFlow` knows the type of an object from an
  `instanceof` (`if (c instanceof Host) host = c`): `on` of a call, and a
  fourth element of a `:result` part. `others` has the fields that a method
  reads of other objects than `this`.

- `SdmapJavaArchive.Jdk`: the super types of common types of the JDK, such
  as `Integer` and `List`. `ClassFile.parse/2` reads the exceptions that a
  method declares (`throws`), and `Exceptions.super/1` gives the super
  class of a common exception.
- `SdmapJavaArchive.Objects.mark/1` names the objects in lists, maps,
  streams, `AtomicReference` and `CompletableFuture`, in variables and in
  private fields, of static fields, and those that `Objects.requireNonNull`
  or `PortA::new` give. It takes all classes of a source, after
  `ClassFile.parse/2`, which no longer calls it. An element of an array
  that only its method fills is one of what the method puts there.
- `SdmapJavaArchive.Implied`: the methods that Java runs without a call in
  the code, such as `toString` for `"" + order`. Calls in control flows
  name the class that the code casts their result to (`"cast"`), for this
  module.
- `SdmapJavaArchive.Reflection`: what calls by reflection run, where the
  code names it. Control flows name the class of a class constant
  (`"class"`), for this module.
- `SdmapJavaArchive.Hierarchy.handed/3` knows what `Runnable`, `Callable`,
  `Comparator` and some other common types of the JDK declare, and gives
  only these methods of a class. `protected?/2` tells whether a method is
  there for sub classes to override.
- `SdmapJavaArchive.Cleanups`: finds the copies that javac makes of a
  `finally` block and of the `close()` of `try (…)`.
- `SdmapJavaArchive.Switches`: puts the switches on texts, enums and types
  together again that javac takes apart. `name/1` puts in the constants of
  enums, once all classes are read.
- `SdmapJavaArchive.Endings`: leads each `throw` to the handlers that may
  catch it (`SdmapJavaArchive.Exceptions`), and ends the flow at calls
  that never return (`System.exit`, a method that always throws).
- Control flows name the objects in `List.of(…)`, `Set.of(…)` and
  `Optional.of(…)`, also where a call takes one out (`objects`).
- Control flows name what the code stores in static fields
  (`static_writes`), a parsed method the calls asked for that it refers to
  (`address_references`), and `SdmapJavaArchive.TextFlow` follows class
  constants (`Order.class`).
- `SdmapJavaArchive.Descriptor.simple_name/1`: a type without the packages
  of its class and of its type arguments, for display names.
- `SdmapJavaArchive.TextFlow` (option `text_flow` of `ClassFile.parse/2`):
  the texts that a method passes to calls, returns and stores, joined
  where branches meet, with the results, elements and lambdas they come
  from.
- Control flows mark calls into the Java platform (`standard_library`) and
  what holds only plain values (`plain_result`, `plain_parameters`).
- `SdmapJavaArchive.ControlFlow` marks calls of and references to
  constructors with `constructor: true`.
- `SdmapJavaArchive.Containers`: which generic types of a table the code of
  an artifact names, for the attribute `containers` of the specification.
- `SdmapJavaArchive.Steps`: the steps `iteration` and `mechanics` of a
  control flow, for the attribute `steps` of the specification.
- `SdmapJavaArchive.Creation`: the steps `creation`, where a control
  flow creates an object step by step (a builder, setters on a new
  object, a constructor that stores its arguments, a copy by
  `toBuilder()` or a `with` method, a routine that sets part of an
  object it is given), from the `on` and `from` of its calls: a step per
  attribute with the calls that compute its value, calls that feed
  several steps, conditions that only set attributes, and loops over
  elements that only add one element to an attribute each time; split
  wherever other code comes between two steps.
  `SdmapJavaArchive.Creation.Roles` tells what each called method does
  to the object.
- `SdmapJavaArchive.Chains`: the steps `chain`, where elements go through
  a chain of operators, from the `on` and `from` of the calls, with the
  types of the elements. A technology says by a behaviour which calls
  start a chain and what each operator does;
  `SdmapJavaArchive.Chains.Collectors` does for the JDK's collectors.
- `SdmapJavaArchive.ControlFlow`: `"indirect": true` on calls by
  reflection.
- `SdmapJavaArchive.DataFlow`: an array that is filled and handed on at
  once (`List.of(a, b, …)`, varargs) is computed from its elements, and a
  call of the superclass's constructor has its arguments.
- `SdmapJavaArchive.Hierarchy.handed/3`: the methods of an object of a
  class that code outside the known classes may call when it gets the
  object as a given type: the public and protected instance methods with
  code that may override or implement a method of a library type.
- `SdmapJavaArchive.ControlFlow`: a `call` node with `"lambda": true` has
  the values that a lambda captures as `"from"`, and the object that a
  method reference is bound to as `"on"` (with `"this": true` for
  `this::method`).
- `SdmapJavaArchive.ControlFlow`: an `update` node, with the sorted
  `"variables"` it stores to, for a branch of a decision that has no other
  step and would otherwise vanish into the decision (the body of a loop
  that only adds up) or into the merge after it. Conditions name the
  length of an array (`i < counts.length`). The control flow decoder
  reads stores of every type and `iinc`.
- `SdmapJavaArchive.DataFlow`: where the values that a method's calls get
  come from, by a forward simulation of the operand stack and the local
  variables through the basic blocks, joined where paths meet. The
  control flow's `call` and `create` nodes have `"on"` (the object a call
  is made on) and `"from"` (what each parameter is given): the result of
  a node, a parameter, `this`, a constant (strings as `"…"`), a field, a
  computed value or one of several values by path, or `nil` where the code
  is not followed.
- `SdmapJavaArchive.ClassFile`: a fluent setter, which stores its only
  parameter in a field of its own class and returns `this` (as the
  methods of a Lombok or hand-written builder do), has the property
  `{:fluent, field}`.
- The control flow's `return` nodes have `"value"`, what the method
  returns there, from the same data flow.
- `SdmapJavaArchive.ClassFile`: a method's `chain` marks the other methods
  that return the object itself: `return this;`, `return self();`, a
  setter that returns `self()` (Lombok's `@SuperBuilder`) and a method
  that adds one element to a collection field (Lombok's `@Singular`).
- `SdmapJavaArchive.ControlFlow`: the decision at the head of a loop over
  the elements of an `Iterable`, an `Iterator`, an `Enumeration` or an
  array (for-each, or the same loop written by hand) has `"for_each"`,
  with the loop variable, its type and what the loop goes over, where the
  class file names them. `SdmapJavaArchive.ClassFile` decodes `istore`
  and `arraylength` for it.
- `SdmapJavaArchive.ControlFlow`: a call on `this` (slot 0, loaded right
  before the call's arguments, in an instance method that never stores
  to it) has `"this": true`. `build/6` takes whether the method is an
  instance method.
- `SdmapJavaArchive.Hierarchy.new/2` takes the types known to exist
  outside the classes, such as in bundled libraries; a call that names
  one that the classes extend or implement directly is inherited, and
  `SdmapJavaArchive.Hierarchy.external/1` lists them.
- `SdmapJavaArchive.Addresses`: a class constant (`X.class`) has the detail
  `{:class, name}`, and its name (`X.class.getName()`) is a text.
- `SdmapJavaArchive.Addresses` sites have `elements`: for an argument that
  is an array the code creates, the details of its elements, such as the
  objects of `additionalInterceptors(new A(), new B())`.
- `SdmapJavaArchive.Addresses` reads `List.of`, `Arrays.asList` and
  `Collections.singletonList` as arrays of their arguments, and a getter
  that returns a list as a property, such as the receiver of
  `getInterceptors().add(…)`.
- `SdmapJavaArchive.Paths` and the option `paths` of
  `SdmapJavaArchive.ClassFile.parse/2`: for each method, the value it
  returns on each path through its bytecode (texts as `Addresses` reads
  them, static types, objects it creates with their constructor
  arguments and calls), the conditions on boolean calls and the calls of
  given methods on the way in order, exception handlers of calls, and
  the calls of given methods with their arguments; helpers of the same
  class are followed three levels deep, loops end, a budget cuts very
  many paths (`truncated`).

### Changed

- The control flow of a method is cut at 5,000 nodes instead of 500.

- A method reference on an object (`repository::save`) names the class of
  the object, as a call on it does, whichever Java version compiled it.
- The `arguments` of a method hold its method references too, with
  `lambda: true` and the type of what each is handed.
- A `write` node of a control flow names what the code stores in the
  field (`value`), as a `return` names what it returns.
- String constants appear as Java writes them (`"open"`, cut after 200
  characters) in conditions, in the data flow and in the `arguments` of a
  call; before, they stood as `"…"`. A condition longer than 200
  characters is cut instead of being `computed`.
- `SdmapJavaArchive.Descriptor.classes/1` scans the descriptor without a
  regular expression, which is several times faster; its result does not
  change.
- Renamed the Mix application `sdm_java_archive` to `sdmap_java_archive` and its modules from
  `SdmJavaArchive` to `SdmapJavaArchive`.

- The call sites of `SdmapJavaArchive.Addresses.scan/4` have `details`:
  for each argument, an integer constant, the values of an array it
  creates (such as varargs) or the class of an object it creates, so
  that registrations such as
  `addInterceptor(new X()).addPathPatterns("/a/**").order(1)` can be read.

- A method's `sequence` keeps its class constants (`{:class, name}`,
  for `X.class`) in code order, and the call sites of
  `SdmapJavaArchive.ClassFile.call_sites/2` list the class constants of
  their statement as `classes`, as in `find(Owner.class, id)`.
- `SdmapJavaArchive.Hierarchy.overrides/1` gives each pair its kind as a
  fourth element: `:implements` for a method without code, `:overrides`
  for one with code.

### Added

- `SdmapJavaArchive.Signature.class/1` gives the class's type parameters
  by name as `type_parameters` (`["T", "ID"]`).
- `SdmapJavaArchive.ControlFlow`: a call node has `"arguments"` when the
  call is given number constants or class literals, one entry per
  parameter, the constant or `nil` (`[nil, "4"]` for `flatMap(…, 4)`).
  Class literals are decoded as constants (`TimeoutException.class`), and
  `invokedynamic` carries how many values it captures. Strings still
  never appear.
- `SdmapJavaArchive.Addresses` follows Spring's resources: `new
  ClassPathResource(path)` is `classpath:` and the path, `new
  FileSystemResource`, `PathResource` and `FileUrlResource` are `file:`
  and the path, `new UrlResource(url)` and `ResourceLoader.getResource`
  and `ResourceUtils.getFile` / `getURL` keep the location as written;
  `getFile`, `getURL` and `getURI` keep the value.
- `SdmapJavaArchive.Addresses`: a call without arguments that returns a
  text, path, URI, URL or Spring resource, outside the Java platform, is
  the part `{:property, member}`, named without `get` (`getExportDir()`
  is `exportDir`). `render/2` writes it like a field, and adjacent parts
  that are not known give one `{}`.

- `SdmapJavaArchive.Addresses` follows Apache Commons IO's
  `FileUtils.getFile` (parts joined with `/`, with or without a parent
  `File`).

- `SdmapJavaArchive.Addresses`: each site has the `receiver` of an instance
  call, such as the `File` of `file.delete()`, read like an argument.

- `SdmapJavaArchive.Addresses` and the option `addresses:` of
  `SdmapJavaArchive.ClassFile.parse/2`: for calls of the named methods, how
  the code assembles each argument from constants, fields, parameters and
  values it does not know: string concatenation (both `invokedynamic` and
  `StringBuilder`/`StringBuffer`), `String.format`, `formatted`, `concat`,
  `valueOf`, `Path.of`, `Paths.get`, `Path.resolve`, `new File`,
  `URI.create`, `new URI` and `UriComponentsBuilder`. `trace/4` looks up
  parameters in the callers, up to `default_trace_depth/0` (3) levels;
  `render/2` writes a value as a pattern with `{}` for what is not known.
  The scan is conservative: any instruction it does not model forgets
  what it knows.

- `SdmapJavaArchive.Copies` and the option `copies: true` of
  `SdmapJavaArchive.ClassFile.parse/2`: each method gets the values its code
  copies from one object into another (`copies`: from a getter call or
  field read, through at most one conversion, to a setter call, field
  write or constructor argument) and the parameters it stores in fields
  of its class (`parameter_fields`). The scan is conservative: any
  instruction it does not model forgets what it knows.
- `SdmapJavaArchive.ClassFile`: each method's `classes` lists the class
  constants (`X.class`) it loads, in code order, without repeats.

- `SdmapJavaArchive.Signature.field/1` and `method/1` read the generic
  signatures of fields and methods. `SdmapJavaArchive.ClassFile` gives each
  field and method its `signature`, and each method its
  `parameter_names`, from `MethodParameters` or else from the
  `LocalVariableTable` of its code; a malformed table gives no names,
  never an error.

- `SdmapJavaArchive.ClassFile.parse/2` takes the option `arguments`: for each
  call of the named methods, each method's `arguments` gives the type of
  the last argument, exact for an object just created and declared for a
  value from a call, a field, a cast, a variable or a parameter.

- `SdmapJavaArchive.ClassFile`: each method's `lambdas` lists the lambdas and
  method references it creates with `LambdaMetafactory`, each with the
  method it calls and the interface method it implements.

- `SdmapJavaArchive.Hierarchy.resolve/2` returns `{:inherited, ref}` for a
  method that a known class inherits from a type that is not known (a
  library or the JDK). `library_types/2` names the types it may come from,
  `inherit/2` adds such methods to the hierarchy, so that known methods
  override or implement them, and `inherited/2` tells them apart.

- A call site of `SdmapJavaArchive.ClassFile.call_sites/2` has its
  `occurrence`: how many calls of the same method come before it in the
  method, to find it among the `call` nodes of the control flow.

- `SdmapJavaArchive.ClassFile` reads the module descriptor of a
  `module-info.class` (`module`: name, exports with their target modules,
  requires).
- `SdmapJavaArchive.Hierarchy.overrides/1`: which method overrides or
  implements which, the nearest ones only, including interface methods
  that a class implements with a method it inherits.
- `SdmapJavaArchive.Hierarchy`: the type hierarchy of parsed classes, the
  resolution of method references as the JVM resolves them (super classes,
  then the most specific default method of super interfaces) and whether a
  method can be overridden.
- The field `invocations` of a parsed method: each call with the way it is
  invoked (`:static`, `:special`, `:virtual` or `:interface`, for lambdas
  and method references the kind of their method handle).
- `SdmapJavaArchive.ControlFlow` and the option `control_flow: true` of
  `SdmapJavaArchive.ClassFile.parse/2`: the control flow of each method as a
  graph of calls, object creation, field reads and writes, decisions with
  named or computed conditions, merges, throws and returns, with guarded
  edges, exception regions and source lines, cut at 500 nodes. Jumps and
  exception ranges that miss the instructions are malformed bytecode.
- Reads of `String` instance fields (`getfield`) are in a method's
  `sequence`, and each call site has its `statement`: the constants and
  field reads since the last call that returns nothing, so that the first
  argument of a call is found behind calls in between.

- The `sequence` of a method also holds the static fields it reads
  (`{:field, ref}`, such as `HttpMethod.DELETE`), and call sites carry
  them as `fields`. Boxing calls (`Long.valueOf` …) no longer count as
  calls between a call and its constants.

- `SdmapJavaArchive.Signature` reads generic class signatures, and each
  parsed class has a `signature` with its generic super class and
  interfaces, written as in Java source.
- `SdmapJavaArchive.ClassFile.call_sites/2` pairs the calls of given methods
  with the string constants loaded before them, marked `heuristic` when a
  call in between may have taken them.
- `SdmapJavaArchive.Properties.entries/1` reads the keys and values of a
  `.properties` file, for analyzers that derive addresses from
  configuration values without recording them.

- `property` of each parsed method: `{:read, field}` for a plain getter and
  `{:write, field}` for a plain setter of a field of its own class, found
  in the bytecode (the whole body only returns the field, or only stores
  the parameter in it, with matching types), not by the method's name.
- `sequence` of each parsed method: its string constants, calls and lambda
  targets in bytecode order, so that analyzers can pair a call with the
  constants and method references before it.
- `call_order` of each parsed method: its calls in the order of their first
  occurrence in the bytecode, next to the sorted `calls`.
- The ZIP reader, class file parser, descriptor and modified UTF-8 decoders,
  and properties reader, moved here from `sdmap_jar` so that framework plugins
  can use them. Their modules are now named `SdmapJavaArchive.*`.
- `SdmapJavaArchive.Properties.keys/1` reads the keys of a `.properties` file
  as `java.util.Properties` does, without its values.
- `SdmapJavaArchive.Zip` reads ZIP64 archives, such as JARs with more than
  65,535 entries, within the same limits as other archives.
- `SdmapJavaArchive.Zip` reads archives behind a prefix, such as the launch
  script of a fully executable Spring Boot JAR, whether their offsets count
  from the start of the file or of the archive. Such JARs were rejected as
  `corrupt_central_directory` before.

### Fixed

- `try (var r = open())` no longer shows the condition `r != null` that javac
  adds before `close()`: the source does not have it.
- A string constant in a control flow stands as `"…"`, never with its
  text, so that a condition on a call with a text argument is named
  (`countByStatus(…) > 0`) instead of "computed".

- `SdmapJavaArchive.ClassFile`: a call of a method of an array, such as
  `clone()`, names `java.lang.Object` instead of the element type.

- `SdmapJavaArchive.ClassFile.parse/1` rejects a class whose own name,
  superclass or interface is an array type
  (`:invalid_constant_reference`) instead of returning a class without a
  name.
