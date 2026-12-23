<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `cli`

A command of a program that is started from a command line, such as
`git log` or `sdmap query entries`. Concept: `call`; contract type:
`operation`. The command gets an answer: its exit code and what it
writes. The code that carries out a command `exposes` it; code that
starts the program with that command, such as a script or another
program, `requests` it.

**Namespace:** the application that the program belongs to, as for an
[`argument`](argument.md) (for an OTP release, the release's name), or
`null` if it is not known.

**Address:** the program's name and the words of the command, joined by
single spaces, as a user types them before any option: `sdmap build`,
`sdmap query entries`. A program without commands has its name as the
address. Only whole commands are contracts: a word that only groups
others, such as `query` in `sdmap query entries`, is not one.

**Attribute `cli`:** `program`, the program's name; `command`, the words
of the command after it, in order (`["query", "entries"]`); `options`,
the long names of the options that the command takes, with their leading
dashes, sorted (`["--config", "--verbose"]`). Each option is also a
contract of the technology [`argument`](argument.md) that the code which
reads it `requires`.

Where the commands of a program come from:

- Elixir and Erlang (analyzer `beam_io`): from each public `main/1` of the
  release's own applications (the convention of escripts), the words of
  its list of arguments that the code compares with constant texts, through
  the functions of the same application that it passes them to, and the
  options it gives `OptionParser.parse/2`. A word after a known word is a
  word of the same command. The code that runs a command `exposes` it,
  with `heuristic: true`. That is the last function shared by the call
  stacks of all places that, after reading the command line, compare the
  command's last word with the same text again (such as a clause
  `command("build", opts)`). The link's `calls` list, for each function
  on the command's paths from there, the functions it calls on them.
  Where no place does, the function that compares the last word when
  reading it exposes the command.
- Java with picocli (analyzer `java_cli`): a class annotated with
  `@Command` that no other class names in its `subcommands` is a program,
  with its `name` as the program's name. The words of a command follow
  the classes in `subcommands` and the methods annotated with `@Command`,
  by their `name`, down to those that have none. A command's options are
  the `@Option` fields of its class, of the class's superclasses and of
  the classes of its `@Mixin` and `@ArgGroup` fields (of a method, its
  `@Option` and `@Mixin` parameters), by their longest name. A command
  method `exposes` its command, and so does a class's own `call()` or
  `run()`. Where the class inherits that method, the methods of the class
  that override a method it calls (such as an abstract `doCall()`, also
  through a superclass in between that overrides one) expose the command,
  with `heuristic: true`.
- Java with Spring Shell (analyzer `java_cli`): a method annotated with
  `@ShellMethod` (its first `key`, the others being aliases, else the
  method's name with words split at capital letters and joined by `-`)
  or with Spring Shell 3's `@Command` (the `command` of its class's
  `@Command`, then its own) is a command. All its parameters are its
  options, by the longest name of their `@ShellOption`, or of the
  `longNames` of their `@Option`, else by their name. The program's name
  is the application's (`spring.application.name`), else the artifact's
  Maven `artifactId`. The method `exposes` the command.
- In Java, the code that exposes a command `requires` its options, with
  `heuristic: true`.
