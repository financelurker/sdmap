<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_lifecycle` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- What entries do to stored data follows a status through methods that check it, such as
  `isPaid()` or `status.isOneOf(...)`, through numbers and texts that stand for the constants of
  an enum, and back from these to the constant. A field of numbers or texts that the code gives
  such values is a status, too, and names the constants. What a bound left out is named as such.
- One function may ask for or set the values of 64 fields before some are left out, not 32.
- The lists of a dataset name fields whose values no code names in one line.
- More writes that always happen are sure and no longer possible: those in a lambda that a call
  surely runs (`awaited`), of an object that is saved before other accesses of its table, those
  before an exception that a handler answers with a write of its own and throws on, and those of a
  function with more fields or records than are told apart.
- `evaluated/5` finds what functions do for any entry, and `usage/4` adds what entries do
  to stored data. Functions that do not depend on each other are evaluated in several
  processes, if these need no copy of the map. Functions that lead back to themselves are
  not evaluated again for each entry.
- What an entry does to data leaves out what its link does not name (`calls`, `uses`),
  such as what a thread does before it waits for messages.
- `usage/4` says of a call that saves an object whether it only creates or only
  updates its record (`saves`), also in code that no entry leads to.
- A change of a value or an access that code makes in a transaction that only reads
  or may be rolled back (`persists`) is possible, with the reason `transaction`.
- `SdmapLifecycle.Report` says these results in words, the same for every
  output.
- `stays` tells where an exception may follow a write that no transaction undoes then.
- `SdmapLifecycle.usage/4` finds what the entries of a map do to its stored
  data: the kinds of access, how they change the values of a field, and which
  values they need before.

### Changed

- `usage/4` names the function of the map where something happens (`at`, `stays`) also if it counts
  only for what a call gives. It named one that the map does not have.
- `usage/4` works out what each entry does on all cores.
- What entries do to data counts for the constants that their code gives: an entry that calls
  `finish(id, false)` no longer has what `finish` does for `true`.
- More than 5 lines of `accesses` or `values of <field>` that differ only in the entry are one line with
  the entries below it (`group`). `Report.brief/2` keeps the first 3 of them and says how
  to list the others.
- What surely happens is told of entries that end without an exception and do not answer
  with an error. What is written on a way with an error answer is possible, and stays.
- An access that the analyzer is not sure of is only possible.
- A call of an interface or abstract method is followed like a direct one
  where the map knows the object and it runs one method, such as a service
  behind an interface. Where the map does not tell which method runs, the
  reason is `dispatch`.

### Fixed

- What a handler saves of a record that it has deleted, before it throws on, was missing with all
  that ran after it, and so it was in a function with more values than are told apart.
- What an entry needs and no entry brings is "possibly no entry in the map …" where some of what
  the map describes was not read.
- A write stays though an error follows also where the code catches the error, logs it and
  throws again: only a call that may undo something (`undoes`) takes that back. A write in a
  transaction that the code itself has not committed yet does not stay (`persists`).
- A write is no longer left out, or an `update` where it may also create, if the code deleted
  the record before and ends with an exception.
- A method round which a cache only stores or removes a value, such as one with `@CacheEvict`
  or `@CachePut`, surely runs. One whose result the cache may have stays possible.
- A loop, or code whose exceptions a `catch` handles and goes on, only makes what is in it
  possible, not all that the function does. Its place is the line of the loop or the
  `catch`.
- Objects of classes that no dataset stores no longer count for the size of a function, so
  fewer functions are too large to follow.
- A write is sure if an entry cannot get to its end without it, also where a `catch` that
  always throws on is round it, or where an exception may follow it.
- A write in a transaction no longer counts as one that stays after an exception.
- `stays` no longer names an exception that only comes where the call that writes gives
  `null`, unless the code of that call shows that it may return `null` after a write.
- A function that reaches more than 256 accesses no longer loses the others: up to 1,024
  are kept. A dataset that is left out says so (`more`), as does a field where a function
  reaches more than 32 fields with values.
- Where saving an object may delete its own record by a cascade, what it does to the
  values is only possible if the code touches a field that no column stores, such as a
  collection, or saves a new object with the key of a record.
- A field whose type is an enum in the map is followed, however it is stored and whether
  or not code compares it with a constant.
- An operation of a write that is only possible (`runs` in `operations`), such as the
  delete of a cascade, no longer counts as sure, nor hides which values the object that
  is saved gets.
- An entry that sets a field to several values that the map does not tell, such
  as two of its parameters, no longer ends the build with an internal error.
- A call that all repositories share (`save` in a generic service) no longer
  counts for the tables of each: its caller says which one it is.
- Where the link of an entry names what methods behind it call (`calls`),
  accesses and changes of values are those of the called methods only.
- A value that code sets on an object that the map does not know, such as one
  from a field, a map or a list, may be set on any object that has this field,
  before or after that is saved: both values are possible, no longer the other
  one for sure.
- A call of a function that never returns limits what goes on, like an
  exception in its place: a change that then depends on it is only possible.
