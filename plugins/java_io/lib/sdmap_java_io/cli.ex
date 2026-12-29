# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.Cli do
  @moduledoc """
  Analyzer `java_cli`: the commands of the command line programs in the
  own classes of each artifact the `jar` analyzer found, from the
  annotations that it read (nothing is executed), as the specification's
  technology `cli` describes them. Each command is an `operation` of the
  technology `cli`, each of its options a `config_source` of the
  technology `argument` that the code running the command `requires`,
  with `heuristic: true`. Both have the application's name
  (`spring.application.name`) as their namespace, or `null`.

  It reads only what the `jar` analyzer adds, not the elements of
  `java_io` or `spring`: those that read commands (`spring`, `ui`) run
  after it, and the order of the others stays.

  **picocli.** A class annotated with `@Command` that no other one names
  in its `subcommands` is a program, with its `name` as the program's
  name. The words of a command follow the `subcommands` and the methods
  annotated with `@Command` of each class, down to the ones that have
  none, which are the commands. The options of a class are its fields
  annotated with `@Option`, those of its superclasses and those of the
  classes of its fields annotated with `@Mixin` or `@ArgGroup`; the
  options of a method are its parameters annotated with `@Option`, and
  those of the classes of its parameters annotated with `@Mixin`. An
  option is named by the longest of its `names`. A command method exposes
  its command; a class's own `call()` or `run()` exposes the class's
  command. Where the class inherits it, the methods of the class that
  override a method the inherited one calls (such as an abstract
  `doCall()`) expose the command, with `heuristic: true`, also through a
  superclass in between that overrides one and calls another; where none
  does, the inherited method exposes it.

  **Spring Shell.** A method annotated with `@ShellMethod` (Spring Shell 2)
  is a command: its words are those of its first `key`, or else its name
  split before capital letters and joined by `-`. Every parameter is an
  option, by the longest of the names its `@ShellOption` gives, or else
  `--` and the parameter's name. A method annotated with `@Command` of
  Spring Shell 3 is a command: its words are those of the `command` of
  its class's `@Command`, if any, then of its own (or else its name, as
  above). Its options are its parameters, by the longest of the
  `longNames` of their `@Option`, or else their name, after `--`. The
  method exposes its command. The program's name is the application's
  name, or else the artifact's Maven `artifactId`, or else the name of
  its file without `.jar`.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.Zip
  alias SdmapJavaIo.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Link}
  alias SdmapSpec.Contract
  alias SdmapSpringConfig.Values

  @command "picocli.CommandLine$Command"
  @option "picocli.CommandLine$Option"
  @mixins ["picocli.CommandLine$Mixin", "picocli.CommandLine$ArgGroup"]
  @shell_method "org.springframework.shell.standard.ShellMethod"
  @shell_option "org.springframework.shell.standard.ShellOption"
  @shell_command "org.springframework.shell.command.annotation.Command"
  @shell_command_option "org.springframework.shell.command.annotation.Option"

  # How many levels of commands below a program are followed.
  @max_depth 16

  @impl true
  def type, do: "java_cli"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do: ["config_source:argument", "exposes:cli", "operation:cli", "requires:argument"]

  @impl true
  def reads, do: ["artifact", "calls", "function", "unit"]

  @doc "Applies if a class or method has an annotation of picocli or Spring Shell."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &annotated?/1)

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the java_cli analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input) do
    by_id = Map.new(input.elements, &{&1.id, &1})

    callees =
      input.links |> Enum.filter(&(&1.type == "calls")) |> Enum.group_by(& &1.from, & &1.to)

    jars = for source <- input.sources, source.type == "jar", do: source.id

    results =
      for artifact <-
            input.elements
            |> Enum.filter(&(&1.type == "artifact" and &1.source in jars))
            |> Enum.sort_by(& &1.id),
          classes = Analyzer.own_classes(input.elements, artifact),
          Enum.any?(classes, &commands?/1),
          do: contribution(artifact, classes, callees, by_id, application(artifact, input))

    {:ok,
     %Contribution{
       elements: results |> Enum.flat_map(& &1.elements) |> Enum.uniq_by(& &1.id),
       links: results |> Enum.flat_map(& &1.links) |> Enum.uniq_by(&Link.sort_key/1),
       diagnostics: Enum.flat_map(results, & &1.diagnostics)
     }}
  end

  # The application's name (`spring.application.name`) from its
  # configuration files in the artifact, if any.
  defp application(artifact, input) do
    with prefix when is_binary(prefix) <- Zip.classpath_root(artifact.attributes["layout"]),
         {:ok, bytes} <- input.read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes),
         values = Values.read_archive(bytes, entries, prefix),
         {:ok, name, _sources} <-
           Values.resolve_profile(values, "default", "${spring.application.name}"),
         name when name != "" <- String.trim(name) do
      name
    else
      _ -> nil
    end
  end

  defp commands?({_key, %{class: class, methods: methods}}),
    do: annotated?(class) or Enum.any?(methods, &annotated?(elem(&1, 1)))

  defp annotated?(%Element{type: type, attributes: attributes}) when type in ["unit", "function"],
    do:
      Enum.any?(
        annotations(attributes),
        &(&1["type"] in [@command, @shell_method, @shell_command])
      )

  defp annotated?(_element), do: false

  # The commands and options of the programs in an artifact: `classes`
  # maps the key of each of its own classes to the class and its methods
  # by key, `callees` the id of a method to the ids of the methods it
  # calls (in order), `by_id` the elements by id; `application` is the
  # application's name, if known.
  defp contribution(artifact, classes, callees, by_id, application) do
    namespace = Contract.namespace(application)
    shell = application || artifact.attributes["artifact"] || file_name(artifact.name)
    context = %{classes: classes, callees: callees, by_id: by_id}

    found = picocli(context) ++ spring_shell(classes, shell)

    commands =
      found
      |> Enum.group_by(&{&1.program, &1.words})
      |> Enum.sort()

    operations =
      for {{program, words}, found} <- commands do
        options = found |> Enum.flat_map(& &1.options) |> Enum.uniq() |> Enum.sort()
        exposes = found |> Enum.flat_map(& &1.exposes) |> Enum.uniq() |> Enum.sort()
        {operation(artifact, namespace, program, words, options), options, exposes}
      end

    arguments =
      operations
      |> Enum.flat_map(&elem(&1, 1))
      |> Enum.uniq()
      |> Map.new(&{&1, argument(artifact, namespace, String.trim_leading(&1, "-"))})

    %{
      elements:
        Enum.map(operations, &elem(&1, 0)) ++ (arguments |> Map.values() |> Enum.sort_by(& &1.id)),
      links:
        for(
          {operation, _, exposes} <- operations,
          {method, attributes} <- exposes,
          do: Link.new("exposes", method, operation.id, attributes)
        ) ++
          for(
            {_, options, exposes} <- operations,
            {method, _} <- exposes,
            option <- options,
            uniq: true,
            do: Link.new("requires", method, arguments[option].id, %{"heuristic" => true})
          ),
      diagnostics:
        for %{cut: key} <- found, uniq: true do
          Diagnostic.warning(
            :limit_exceeded,
            "commands more than #{@max_depth} levels below a program are not followed",
            %{"element" => classes[key].class.id}
          )
        end
    }
  end

  ## picocli

  defp picocli(context) do
    commands =
      for {key, %{class: class}} <- context.classes,
          %{"values" => values} <- [annotation(class.attributes, @command)],
          into: %{},
          do: {key, values}

    named = commands |> Map.values() |> Enum.flat_map(&subcommands/1) |> MapSet.new()

    for {key, values} <- Enum.sort(commands),
        not MapSet.member?(named, key),
        is_binary(values["name"]),
        command <- commands(key, [], commands, context, 0),
        do: Map.put(command, :program, values["name"])
  end

  defp subcommands(values) do
    for %{"class" => class} <- List.wrap(values["subcommands"]), is_binary(class), do: class
  end

  # The commands below a class, each with the words after the program; `cut`
  # is the class whose commands are not followed.
  defp commands(key, words, _commands, _context, depth) when depth > @max_depth,
    do: [%{words: words, options: [], exposes: [], cut: key}]

  defp commands(key, words, commands, context, depth) do
    below =
      for class <- subcommands(commands[key]),
          name = commands[class]["name"],
          is_binary(name),
          command <- commands(class, words ++ split(name), commands, context, depth + 1),
          do: command

    methods =
      for {_, method} <- Enum.sort(context.classes[key].methods),
          %{"values" => %{"name" => name}} <- [annotation(method.attributes, @command)],
          is_binary(name),
          do: %{
            words: words ++ split(name),
            options: method_options(method, context.classes),
            exposes: [{method.id, %{}}]
          }

    case below ++ methods do
      [] ->
        [
          %{
            words: words,
            options: class_options([key], context.classes),
            exposes: runs(key, context)
          }
        ]

      found ->
        found
    end
  end

  # The options of the classes: their own, their superclasses' and their
  # mixins', each class once.
  defp class_options(keys, classes, seen \\ [])
  defp class_options([], _classes, _seen), do: []

  defp class_options([key | rest], classes, seen) do
    with false <- key in seen, %{class: class} <- classes[key] do
      fields = List.wrap(class.attributes["fields"])

      {options, mixins} =
        options(for field <- fields, a <- annotations(field), do: {a, field["type"]})

      above = [class.attributes["super"] | mixins]
      options ++ class_options(above ++ rest, classes, [key | seen])
    else
      _ -> class_options(rest, classes, seen)
    end
  end

  # What annotations name as options, and the types that they mix in, each
  # given with the type that it stands on.
  defp options(annotated) do
    {for(
       {%{"type" => @option, "values" => values}, _} <- annotated,
       option <- List.wrap(longest(values["names"])),
       do: option
     ), for({%{"type" => mixin}, type} when mixin in @mixins <- annotated, do: type)}
  end

  defp method_options(method, classes) do
    types = List.wrap(method.attributes["parameters"])

    {options, mixins} =
      method
      |> parameter_annotations()
      |> Enum.with_index()
      |> Enum.flat_map(fn {annotations, i} ->
        for a <- annotations, do: {a, Enum.at(types, i)}
      end)
      |> options()

    options ++ class_options(mixins, classes)
  end

  # The methods that run a class's command: its own `call()` or `run()`,
  # or what the inherited one calls that the class overrides.
  defp runs(key, context) do
    case own_run(key, context.classes) do
      [] ->
        case inherited_run(key, context.classes) do
          nil -> []
          {method, class} -> overriding(key, method, class, context)
        end

      methods ->
        Enum.map(methods, &{&1.id, %{}})
    end
  end

  defp own_run(key, classes) do
    for {method_key, method} <- Enum.sort(classes[key].methods),
        String.match?(method_key, ~r/#(call\(\)L[^;]+;|run\(\)V)$/),
        not synthetic?(method),
        do: method
  end

  defp inherited_run(key, classes) do
    Enum.find_value(tl(chain(key, nil, classes, [])), fn above ->
      method = List.first(own_run(above, classes))
      method && {method, above}
    end)
  end

  # The methods below `class` in the chain of `key` that override a method
  # `method` calls: the class's own expose its command; through one of a
  # class in between, its calls are looked at in turn.
  defp overriding(key, method, class, context) do
    chain = chain(key, class, context.classes, [])

    overrides =
      for callee <- Map.get(context.callees, method.id, []),
          %Element{key: callee_key} <- [context.by_id[callee]],
          signature = signature(callee_key),
          {owner, found} <- declared(chain, signature, context.classes),
          uniq: true,
          do: {owner, found}

    case Enum.filter(overrides, &(elem(&1, 0) == key)) do
      [] ->
        case overrides do
          [{owner, found} | _] -> overriding(key, found, owner, context)
          [] -> [{method.id, %{"heuristic" => true}}]
        end

      own ->
        for {_, found} <- own, do: {found.id, %{"heuristic" => true}}
    end
  end

  # The classes from `key` up to, not including, `top`, each once.
  defp chain(key, top, classes, acc) do
    cond do
      key == top or key in acc -> Enum.reverse(acc)
      classes[key] == nil -> Enum.reverse(acc)
      true -> chain(classes[key].class.attributes["super"], top, classes, [key | acc])
    end
  end

  # The first class of the chain that declares a method with the signature,
  # with that method, unless it is abstract.
  defp declared(chain, signature, classes),
    do: Enum.find_value(chain, [], &declared_in(&1, classes[&1].methods[&1 <> signature]))

  defp declared_in(_key, nil), do: nil
  defp declared_in(key, method), do: if(abstract?(method), do: [], else: [{key, method}])

  defp signature(key), do: key |> String.split("#", parts: 2) |> List.last() |> then(&("#" <> &1))

  ## Spring Shell

  defp spring_shell(classes, program) do
    for {_key, %{class: class, methods: methods}} <- Enum.sort(classes),
        {_, method} <- Enum.sort(methods),
        command <- shell_command(class, method),
        do: Map.merge(command, %{program: program, exposes: [{method.id, %{}}]})
  end

  defp shell_command(class, method) do
    cond do
      a = annotation(method.attributes, @shell_method) ->
        [
          %{
            words: shell_words(a, method),
            options: shell_options(method, @shell_option, "value", "")
          }
        ]

      a = annotation(method.attributes, @shell_command) ->
        [
          %{
            words: shell3_words(class, a, method),
            options: shell_options(method, @shell_command_option, "longNames", "--")
          }
        ]

      true ->
        []
    end
  end

  # Spring Shell 2: the first key, else the method's name.
  defp shell_words(annotation, method) do
    case List.wrap(annotation["values"]["key"]) do
      [key | _] when key != "" -> split(key)
      _ -> [kebab(method_name(method))]
    end
  end

  # Spring Shell 3: the class's command, then the method's, else its name.
  defp shell3_words(class, annotation, method) do
    prefix =
      case annotation(class.attributes, @shell_command) do
        %{"values" => values} -> words(values["command"])
        nil -> []
      end

    case words(annotation["values"]["command"]) do
      [] -> prefix ++ [kebab(method_name(method))]
      own -> prefix ++ own
    end
  end

  # Each parameter, by the longest name its annotation gives (with
  # `prefix`), or else by its name.
  defp shell_options(method, type, key, prefix) do
    names = List.wrap(method.attributes["parameter_names"])

    for {annotations, index} <- Enum.with_index(parameter_annotations(method, length(names))),
        option =
          (case Enum.find(annotations, &(&1["type"] == type)) do
             %{"values" => values} -> longest(Enum.map(List.wrap(values[key]), &(prefix <> &1)))
             nil -> nil
           end) || name_option(Enum.at(names, index)),
        option != nil,
        do: option
  end

  defp name_option(name) when is_binary(name) and name != "", do: "--" <> name
  defp name_option(_name), do: nil

  ## Helpers

  defp annotations(%{"annotations" => list}) when is_list(list), do: list
  defp annotations(_attributes), do: []

  defp annotation(attributes, type), do: Enum.find(annotations(attributes), &(&1["type"] == type))

  # The annotations of each parameter, at least `count` of them.
  defp parameter_annotations(method, count \\ 0) do
    list =
      case method.attributes["parameter_annotations"] do
        list when is_list(list) -> Enum.map(list, &List.wrap/1)
        _ -> []
      end

    list ++ List.duplicate([], max(count - length(list), 0))
  end

  # The longest name that starts with a dash.
  defp longest(names) do
    names
    |> List.wrap()
    |> Enum.filter(&(is_binary(&1) and String.starts_with?(&1, "-")))
    |> Enum.max_by(&{String.length(&1), &1}, fn -> nil end)
  end

  defp words(value),
    do: value |> List.wrap() |> Enum.filter(&is_binary/1) |> Enum.flat_map(&split/1)

  defp split(text), do: String.split(text, " ", trim: true)

  defp kebab(name),
    do: name |> String.replace(~r/(?<=[a-z0-9])([A-Z])/, "-\\1") |> String.downcase()

  defp method_name(method),
    do: method.key |> String.split("#") |> List.last() |> String.split("(") |> hd()

  defp synthetic?(method), do: "synthetic" in List.wrap(method.attributes["access"])
  defp abstract?(method), do: "abstract" in List.wrap(method.attributes["access"])

  defp file_name(name) do
    name |> String.replace_suffix(".jar", "") |> String.replace(~r/[-_]\d[\w.-]*$/, "")
  end

  ## Elements

  defp operation(artifact, namespace, program, words, options) do
    address = Enum.join([program | words], " ")

    Element.new("operation", artifact.source, Contract.key("cli", namespace, address),
      name: address,
      parent: artifact.id,
      layers: ["cli"],
      attributes: %{
        "contract" => Contract.attribute("call", "cli", namespace, address),
        "shown_in" => "CLI",
        "cli" => %{"program" => program, "command" => words, "options" => options}
      }
    )
  end

  defp argument(artifact, namespace, name) do
    Element.new("config_source", artifact.source, Contract.key("argument", namespace, name),
      name: name,
      parent: artifact.id,
      layers: ["config"],
      attributes: %{
        "contract" => Contract.attribute("configuration", "argument", namespace, name),
        "argument" => %{"name" => name}
      }
    )
  end
end
