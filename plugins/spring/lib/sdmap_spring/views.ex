# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Views do
  @moduledoc """
  What the handler methods of view controllers (`@Controller` without
  `@ResponseBody`) hand to their views: the attributes of the model, with
  their types, and the views they return on each path, with a heuristic
  assignment of each path to a success (`ok`) or an error.

  Model attributes come from

    * the `@ModelAttribute` methods of the controller and of each
      `@ControllerAdvice` that applies to it (`source: "method"`), which
      Spring calls before every handler of the controller: the attribute
      a method returns, or those that a method returning nothing adds to
      its `Model` in its code;
    * the handler's `@ModelAttribute` parameters, and parameters that
      Spring binds as model attributes without the annotation: without
      another annotation that binds them (such as `@RequestParam`, also as
      a meta-annotation), of a type that is not simple (`String`, numbers,
      dates, enums, and arrays of them) and not one that Spring resolves
      otherwise (its own types, servlet types, …); these are
      `heuristic: true` where the type is not in the map, or where the
      artifact has an argument resolver of its own, which may take them
      (`source: "parameter"`);
    * calls in the handler's code, also in helpers of the same class
      that it calls: `addAttribute` of a `Model` or `ModelMap`, `put` of
      a `Map` parameter, `addObject` of a `ModelAndView`, and
      `addFlashAttribute` of `RedirectAttributes` (`flash: true`, for the
      model of the redirect's target) (`source: "code"`).

  A name that Spring derives from the type (an attribute added without a
  name, or a parameter without one) is derived in the same way,
  `owner` for `Owner` and `ownerList` for a `List<Owner>`. For an
  attribute that code adds or a method returns it is `heuristic: true`,
  since the type at run time may differ; for a parameter, Spring takes the
  declared type.

  Views come from the values a handler returns: a `String` view name, a
  `ModelAndView` with its view name (constructor or `setViewName`) and a
  `RedirectView`, and for a method that returns nothing (and does not
  write the response itself) the view Spring derives from each constant
  path of its mapping (`/vets/summary` gives `vets/summary`, without a
  file extension). `redirect:` and `forward:` give the `kind` and are not
  part of the `target`; a part of the text that the code computes is
  `{}`. Whether a path is an `error` or `ok` is told by the last of these
  on the way: a branch on `hasErrors()`, `hasFieldErrors()` or
  `hasGlobalErrors()` of `Errors` or `BindingResult` (the true branch is
  an error, the false one a success), or a call of their `reject` or
  `rejectValue` (an error). A path through an exception handler is an
  error. Any other path is `ok` if it is the method's only view or
  another path is an error; otherwise the code branches on something
  else, and it is `unspecified`. This is a heuristic, and marked so.

  Only texts that are view names or URLs are recorded (as the templates'
  `view_name` is), never values of attributes.
  """

  alias SdmapJavaArchive.{Addresses, ClassFile}
  alias SdmapSpring.{Java, Web, WebAspects}

  @model_attribute "org.springframework.web.bind.annotation.ModelAttribute"
  @models ~w(org.springframework.ui.Model org.springframework.ui.ModelMap
             org.springframework.ui.ExtendedModelMap org.springframework.ui.ConcurrentModel
             org.springframework.validation.support.BindingAwareModelMap
             org.springframework.validation.support.BindingAwareConcurrentModel)
  @model_and_view "org.springframework.web.servlet.ModelAndView"
  @redirect_view "org.springframework.web.servlet.view.RedirectView"
  @redirect_attributes "org.springframework.web.servlet.mvc.support.RedirectAttributes"
  @errors ~w(org.springframework.validation.Errors org.springframework.validation.BindingResult)
  @checks ~w(hasErrors hasFieldErrors hasGlobalErrors)
  @rejects ~w(reject rejectValue)

  @targets for(m <- @models, n <- ~w(addAttribute put), do: {m, n}) ++
             [
               {"java.util.Map", "put"},
               {@model_and_view, "addObject"},
               {@model_and_view, "setViewName"},
               {@redirect_attributes, "addFlashAttribute"}
             ] ++ for(e <- @errors, n <- @rejects, do: {e, n})

  @simple_prefixes ~w(java.lang. java.math. java.time. java.net. java.util.concurrent.atomic.)
  @simple ~w(java.util.Date java.util.Locale java.util.UUID java.util.TimeZone java.util.Currency
             java.util.Optional java.nio.charset.Charset java.nio.file.Path
             java.util.regex.Pattern)
  # What makes a class of the artifact simple (`BeanUtils.isSimpleValueType`)
  # or resolved by its type, as a super type.
  @simple_supers ~w(java.lang.Enum java.lang.CharSequence java.lang.Number java.util.Date
                    java.time.temporal.Temporal java.time.ZoneId java.util.TimeZone)
  @resolved_supers ~w(java.security.Principal java.util.Map java.io.InputStream java.io.Reader
                      java.io.OutputStream java.io.Writer java.io.File
                      org.springframework.security.core.Authentication
                      org.springframework.web.context.request.WebRequest
                      org.springframework.validation.Errors org.springframework.ui.Model)
  # Annotations of Spring that do not say where a parameter comes from.
  @neutral ~w(org.springframework.validation. org.springframework.lang.
              org.springframework.format.)
  @resolved_prefixes ~w(org.springframework. jakarta.servlet. javax.servlet. java.io.
                        java.security. java.util.Map java.util.function. reactor.)
  @collections ~w(java.util.List java.util.Collection java.util.Set java.util.SortedSet
                  java.util.Iterable java.lang.Iterable java.util.ArrayList java.util.LinkedList
                  java.util.HashSet java.util.LinkedHashSet java.util.TreeSet)

  @doc """
  The facts of each handler method of the view controllers among
  `classes`, by method id: `%{"model" => [...], "views" => [...]}`, each
  left out if empty. `handlers` are the ids of the handler methods,
  `read` reads a class file. Classes that cannot be read are left out.
  """
  @spec facts(
          Java.t(),
          [SdmapSdk.Element.t()],
          MapSet.t(String.t()),
          (SdmapSdk.Element.t() -> {:ok, binary()} | {:error, term()})
        ) :: %{String.t() => map()}
  def facts(java, classes, handlers, read) do
    controllers = Enum.filter(classes, &Web.view_controller?(java, &1))

    advices =
      for class <- classes, a = WebAspects.advice(java, class), a != nil, do: {class, a}

    own_resolver? = own_resolver?(java)

    parsed =
      controllers
      |> Enum.flat_map(&Java.super_classes(java, &1))
      |> Kernel.++(Enum.map(advices, &elem(&1, 0)))
      |> Enum.uniq_by(& &1.id)
      |> Map.new(&{&1.id, parse(&1, read)})

    for controller <- controllers,
        hierarchy = Java.super_classes(java, controller),
        applying = for({c, a} <- advices, WebAspects.in_scope?(java, a, controller), do: c),
        shared = model_methods(java, hierarchy ++ applying, parsed),
        mappings = mappings(java, controller),
        class <- hierarchy,
        method <- Java.methods(java, class),
        MapSet.member?(handlers, method.id),
        not Web.response_body?(java, method),
        given = shared ++ parameter_attributes(java, method, own_resolver?),
        facts = method_facts(method, parsed[class.id], given, mappings[method.id]),
        facts != %{},
        reduce: %{} do
      acc -> Map.put_new(acc, method.id, facts)
    end
  end

  defp parse(class, read) do
    with {:ok, bytes} <- read.(class),
         {:ok, parsed} <- ClassFile.parse(bytes, paths: @targets) do
      Map.new(parsed.methods, &{"#{class.key}##{&1.name}#{&1.descriptor}", &1.paths})
    else
      _ -> %{}
    end
  end

  # The paths of the controller's handler methods, by method id.
  defp mappings(java, controller) do
    base = Web.class_mapping(java, controller)

    for {method, annotations} <- Web.handlers(java, controller, &Web.mapped?(java, &1)),
        into: %{} do
      paths = for {_http, path, _, _} <- Web.method_endpoints(java, annotations, base), do: path
      {method.id, paths |> Enum.uniq() |> Enum.sort()}
    end
  end

  defp method_facts(method, paths, given, mapped) do
    scan = if paths, do: paths[method.key]

    model =
      (given ++ code_attributes(method, scan))
      |> Enum.uniq()
      |> Enum.sort_by(&{&1["name"], &1["source"], &1["type"] || "", &1["line"] || 0, &1})

    views =
      (scan && scan.returns)
      |> List.wrap()
      |> Enum.flat_map(&view/1)
      |> Enum.uniq()
      |> settle()
      |> Kernel.++(default_views(method, mapped))
      |> Enum.sort_by(&{&1["line"] || 0, &1["kind"], &1["target"], &1["outcome"], &1})

    %{"model" => model, "views" => views}
    |> Enum.reject(fn {_, v} -> v == [] end)
    |> Map.new()
  end

  ## Model attributes

  # The @ModelAttribute methods that are not handlers, of the controller
  # and of the advice that applies to it, for every handler of the
  # controller: the attribute a method returns, or those that a method
  # returning nothing adds to its model.
  defp model_methods(java, classes, parsed) do
    for class <- classes,
        m <- Java.methods(java, class),
        annotation <- Java.find(java, Java.annotations(m), @model_attribute),
        not Web.mapped?(java, m),
        entry <- method_attributes(m, annotation, parsed[class.id]),
        do: entry |> Map.delete("line") |> Map.put("source", "method") |> Map.put("method", m.key)
  end

  defp method_attributes(m, annotation, paths) do
    case m.attributes["returns"] do
      nil -> []
      "void" -> code_attributes(m, paths && paths[m.key])
      type -> List.wrap(named(annotation, type, m.attributes["generic_returns"]))
    end
  end

  defp parameter_attributes(java, method, own_resolver?) do
    types = Map.get(method.attributes, "parameters", [])
    generics = Map.get(method.attributes, "generic_parameters", [])
    annotations = Map.get(method.attributes, "parameter_annotations", [])

    for {type, i} <- Enum.with_index(types),
        own = Enum.at(annotations, i) || [],
        entry = parameter_attribute(java, own, type, Enum.at(generics, i), own_resolver?),
        entry != nil,
        do: Map.put(entry, "source", "parameter")
  end

  defp parameter_attribute(java, annotations, type, generic, own_resolver?) do
    case Java.find(java, annotations, @model_attribute) do
      [annotation | _] ->
        parameter(annotation, type, generic, true)

      [] ->
        sure? = not own_resolver? and java.types[component(type)] != nil
        if implicit?(java, annotations, type, generic), do: parameter(%{}, type, generic, sure?)
    end
  end

  # Spring names it after the declared type, so that the name is certain.
  defp parameter(annotation, type, generic, sure?) do
    with %{} = entry <- named(annotation, type, generic),
         do: entry |> Map.delete("heuristic") |> put_if(not sure?, "heuristic", true)
  end

  # A parameter that Spring binds as a model attribute without
  # @ModelAttribute: no other annotation binds it, and its type is neither
  # simple nor one that Spring resolves otherwise.
  defp implicit?(java, annotations, type, generic) do
    not bound?(java, annotations, []) and not simple?(java, type) and
      not resolved?(java, item(type, generic))
  end

  # Whether an annotation, or one on the artifact's own annotation class,
  # tells Spring where the parameter comes from.
  defp bound?(java, annotations, seen) do
    Enum.any?(annotations, fn %{"type" => type} ->
      own = java.types[type]

      (String.starts_with?(type, "org.springframework.") and
         not String.starts_with?(type, @neutral)) or
        (own != nil and type not in seen and bound?(java, Java.annotations(own), [type | seen]))
    end)
  end

  defp simple?(java, type) do
    type = component(type)

    type in ~w(boolean byte char short int long float double) or type in @simple or
      String.starts_with?(type, @simple_prefixes) or extends?(java, type, @simple_supers)
  end

  defp resolved?(java, type),
    do: String.starts_with?(type, @resolved_prefixes) or extends?(java, type, @resolved_supers)

  defp extends?(java, type, supers) do
    class = java.types[type]
    class != nil and Enum.any?(WebAspects.supertypes(java, class), &(&1 in supers))
  end

  # An argument resolver of the artifact itself, which Spring asks before
  # it binds a parameter without annotation.
  defp own_resolver?(java) do
    Enum.any?(Java.classes(java), fn class ->
      java
      |> WebAspects.supertypes(class)
      |> Enum.any?(
        &(String.starts_with?(&1, "org.springframework.web.") and
            String.ends_with?(&1, "ArgumentResolver"))
      )
    end)
  end

  defp component(type), do: String.replace_suffix(type, "[]", "")

  # The type itself, or that of the items of an array or collection, such
  # as `MultipartFile` in a list.
  defp item(type, generic) do
    case type in @collections and Java.type_arguments(generic || type) do
      {_, [item]} -> item
      _ -> component(type)
    end
  end

  # An entry with the annotation's name, or else the name Spring derives
  # from the type; nil if it derives none.
  defp named(annotation, type, generic) do
    name = Java.string(annotation, "value") || Java.string(annotation, "name")

    {name, heuristic} =
      if name, do: {name, false}, else: {convention(type, generic), true}

    if name do
      %{"name" => name}
      |> Map.merge(types(type, generic))
      |> put_if(heuristic, "heuristic", true)
    end
  end

  # Calls in the code that add an attribute to the model.
  defp code_attributes(_method, nil), do: []

  defp code_attributes(method, scan) do
    parameters = Map.get(method.attributes, "parameters", [])
    Enum.flat_map(scan.calls, &code_attribute(&1, parameters))
  end

  defp code_attribute(%{call: {class, name, _}, receiver: r, arguments: args, line: line}, params) do
    flash = class == @redirect_attributes

    adds? =
      cond do
        class in @models -> name in ~w(addAttribute put)
        class == "java.util.Map" -> map_parameter?(r, params)
        class == @model_and_view -> name == "addObject"
        flash -> true
        true -> false
      end

    if adds?, do: added(args, line, flash), else: []
  end

  defp map_parameter?(%{parameter: i}, params), do: Enum.at(params, i) == "java.util.Map"
  defp map_parameter?(_receiver, _params), do: false

  defp added([key, value], line, flash) do
    case constant(key) do
      nil -> []
      name -> [code_entry(%{"name" => name}, value, line, flash)]
    end
  end

  defp added([value], line, flash) do
    case convention(value[:type], nil) do
      nil -> []
      name -> [code_entry(%{"name" => name, "heuristic" => true}, value, line, flash)]
    end
  end

  defp added(_args, _line, _flash), do: []

  defp code_entry(entry, value, line, flash) do
    entry
    |> Map.merge(types(value[:type], nil))
    |> Map.put("source", "code")
    |> put_if(line != nil, "line", line)
    |> put_if(flash, "flash", true)
  end

  defp types(type, generic) do
    known = if type in [nil, "java.lang.Object"], do: %{}, else: %{"type" => type}
    if generic && generic != type, do: Map.put(known, "generic_type", generic), else: known
  end

  @doc """
  The name Spring gives a model attribute of a type, as
  `Conventions.getVariableName` does: the simple class name with a lower
  case first letter (unless its first two letters are upper case), and
  `List` after the element type for an array or a collection whose
  element type is known; nil if it cannot be told from the type.

      iex> SdmapSpring.Views.convention("io.sdmap.Owner", nil)
      "owner"
      iex> SdmapSpring.Views.convention("java.util.List", "java.util.List<io.sdmap.PetType>")
      "petTypeList"
      iex> SdmapSpring.Views.convention("io.sdmap.URLInfo", nil)
      "URLInfo"
  """
  @spec convention(String.t() | nil, String.t() | nil) :: String.t() | nil
  def convention(nil, _generic), do: nil
  def convention("java.lang.Object", _generic), do: nil

  def convention(type, _generic) when type in ~w(boolean byte char short int long float double),
    do: nil

  def convention(type, generic) do
    cond do
      String.ends_with?(type, "[]") ->
        list(String.replace_suffix(type, "[]", ""))

      type in @collections ->
        case generic && Java.type_arguments(generic) do
          {_, [element]} -> list(element)
          _ -> nil
        end

      String.starts_with?(type, "java.util.") ->
        nil

      true ->
        decapitalize(short(type))
    end
  end

  defp list(element) do
    if String.contains?(element, ["<", "[", "?"]) or element == "java.lang.Object",
      do: nil,
      else: decapitalize(short(element)) <> "List"
  end

  defp short(type),
    do: type |> String.split(["."]) |> List.last() |> String.split("$") |> List.last()

  defp decapitalize(<<a::utf8, b::utf8, _::binary>> = name) when a in ?A..?Z and b in ?A..?Z,
    do: name

  defp decapitalize(<<a::utf8, rest::binary>>), do: String.downcase(<<a::utf8>>) <> rest
  defp decapitalize(""), do: nil

  ## Views

  defp view(%{value: nil}), do: []

  defp view(%{value: value} = r) do
    case returned(value) do
      nil ->
        []

      text ->
        {kind, target} = kind(Addresses.render(text, fn _ -> nil end))
        {outcome, condition} = outcome(r)

        [
          %{"kind" => kind, "target" => target, "outcome" => outcome, "heuristic" => true}
          |> put_if(condition != nil, "condition", condition)
          |> put_if(r.line != nil, "line", r.line)
        ]
    end
  end

  @writers ~w(Ljakarta/servlet/http/HttpServletResponse; Ljavax/servlet/http/HttpServletResponse;
              Ljakarta/servlet/ServletResponse; Ljavax/servlet/ServletResponse;
              Ljava/io/OutputStream; Ljava/io/Writer;)

  # The view of a method that returns nothing and does not write the
  # response itself: Spring derives its name from the request path
  # (`DefaultRequestToViewNameTranslator`), without leading and trailing
  # slashes and the file extension. Only constant paths give one; a path
  # with a variable names a view by the value at run time.
  defp default_views(method, mapped) do
    descriptor = method.key |> String.split("#") |> List.last()

    if String.ends_with?(descriptor, ")V") and not String.contains?(descriptor, @writers) do
      for path <- List.wrap(mapped),
          not String.contains?(path, ["{", "*", "?"]),
          name = view_name(path),
          name != "",
          uniq: true,
          do: %{"kind" => "view", "target" => name, "outcome" => "ok", "heuristic" => true}
    else
      []
    end
  end

  defp view_name(path) do
    path = path |> String.trim("/")

    case String.split(path, "/") |> List.last() |> String.split(".") do
      [_] -> path
      _ -> String.replace(path, ~r/\.[^.\/]*\z/, "")
    end
  end

  # A path that nothing tells is a success where that is the only
  # reading: the method's only view, or a view beside one that an error
  # check tells apart. Otherwise its code branches on something else, and
  # the outcome is `unspecified`.
  defp settle(views) do
    ok? = length(views) == 1 or Enum.any?(views, &(&1["outcome"] == "error"))

    for v <- views do
      if v["outcome"] == :undecided,
        do: %{v | "outcome" => if(ok?, do: "ok", else: "unspecified")},
        else: v
    end
  end

  # The view name or URL of a returned value, as parts of a text.
  defp returned(%{type: "java.lang.String", text: text}), do: text

  defp returned(%{object: %{class: @model_and_view} = object}) do
    set = for %{name: "setViewName", arguments: [arg]} <- object.calls, do: arg

    case {List.last(set), object.arguments} do
      {%{text: text}, _} -> text
      {nil, [%{type: "java.lang.String", text: text} | _]} -> text
      _ -> nil
    end
  end

  defp returned(%{object: %{class: @redirect_view, arguments: [%{text: text} | _]}}),
    do: [{:text, "redirect:"} | text]

  defp returned(_value), do: nil

  defp kind("redirect:" <> target), do: {"redirect", target}
  defp kind("forward:" <> target), do: {"forward", target}
  defp kind(view), do: {"view", view}

  # The last step that tells: a check of the errors (true is an error,
  # false a success) or a rejection (an error); then an exception handler
  # on the way (an error).
  defp outcome(r) do
    decided =
      Enum.reduce(r.steps, nil, fn
        {:condition, {class, name, _}, taken}, _acc when class in @errors and name in @checks ->
          if taken, do: {"error", name <> "()"}, else: {"ok", nil}

        {:call, {class, name, _}}, _acc when class in @errors and name in @rejects ->
          {"error", name <> "(…)"}

        _, acc ->
          acc
      end)

    cond do
      r.caught -> {"error", "catch " <> r.caught}
      decided -> decided
      true -> {:undecided, nil}
    end
  end

  ## Helpers

  defp constant(%{text: parts}) do
    if parts != [] and Enum.all?(parts, &match?({:text, _}, &1)),
      do: Enum.map_join(parts, fn {:text, t} -> t end)
  end

  defp constant(_value), do: nil

  defp put_if(map, true, key, value), do: Map.put(map, key, value)
  defp put_if(map, _false, _key, _value), do: map
end
