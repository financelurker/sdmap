# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.War do
  @moduledoc """
  What a WAR without Spring Boot declares in XML: the path its
  `DispatcherServlet` is mapped to in `WEB-INF/web.xml`, and the beans of
  the Spring XML files its contexts load. `imported/5` reads the beans of
  the files that an `@ImportResource` names, in an archive of any layout.

  ## Servlet prefix

  If `web.xml` maps exactly one `DispatcherServlet` to exactly one URL
  pattern of the form `/app/*`, the prefix is `/app`; for `/`, `/*` or an
  extension pattern such as `*.htm` it is empty. With several dispatcher
  servlets or patterns the prefix is left empty and a warning says why.

  ## Context files

  The files named by the `contextConfigLocation` parameters of the context
  and of each `DispatcherServlet`, or Spring's defaults
  (`/WEB-INF/applicationContext.xml` with a `ContextLoaderListener`,
  `/WEB-INF/<servlet-name>-servlet.xml`), and the files they `<import>`.
  `classpath:` locations are looked up below `WEB-INF/classes/`; `*` and
  `**` match within a directory and across directories.

  ## Beans

  Each `<bean>` with a `class`, including nested ones: its `id` and `name`s,
  the beans it refers to (`ref` attributes, `<ref bean>`, `p:…-ref`), and
  the configuration keys its values read (`${…}` placeholders).

  ## Aspects

  Each `<aop:config>` and `<tx:advice>`, for `SdmapSpring.XmlAop`.

  ## Filters

  Each `<filter>` with a `filter-class`, and the `url-pattern`s and
  `servlet-name`s of its `<filter-mapping>`s, with whether a servlet name
  is a `DispatcherServlet`.

  ## View resolvers

  The `prefix` and `suffix` of each `InternalResourceViewResolver` or
  `UrlBasedViewResolver` bean and each `<mvc:jsp>` in `<mvc:view-resolvers>`
  (default `/WEB-INF/` and `.jsp`), which turn a view name into the path
  of a JSP. A resolver whose prefix or suffix holds a `${…}` placeholder is
  left out: configuration values are not read.

  All files are untrusted and read with `SdmapXml`; a file that cannot
  be read is reported as a warning and skipped.
  """

  alias SdmapJavaArchive.Zip
  alias SdmapSpring.XmlAop
  alias SdmapSpringConfig, as: Config

  @dispatcher "org.springframework.web.servlet.DispatcherServlet"
  @loader "org.springframework.web.context.ContextLoaderListener"
  @beans_ns ["http://www.springframework.org/schema/beans", ""]
  @mvc_ns "http://www.springframework.org/schema/mvc"
  @view_resolvers [
    "org.springframework.web.servlet.view.InternalResourceViewResolver",
    "org.springframework.web.servlet.view.UrlBasedViewResolver"
  ]
  @max_files 100
  @classes "WEB-INF/classes/"

  @typedoc "A bean declared in XML."
  @type bean :: %{
          class: String.t(),
          id: String.t() | nil,
          names: [String.t()],
          file: String.t(),
          refs: [String.t()],
          keys: [String.t()]
        }

  @typedoc "The prefix and suffix that a view resolver adds to a view name."
  @type view :: %{prefix: String.t(), suffix: String.t()}

  @typedoc """
  A servlet filter of `web.xml`: its class, name, the URL patterns of its
  mappings, and whether a mapping names a `DispatcherServlet`.
  """
  @type filter :: %{
          class: String.t(),
          name: String.t(),
          patterns: [String.t()],
          dispatcher: boolean()
        }

  @typedoc "What the WAR declares: servlet prefix, beans, aspects, filters, view resolvers, and warnings."
  @type t :: %{
          prefix: String.t(),
          beans: [bean()],
          aop: [XmlAop.found()],
          filters: [filter()],
          views: [view()],
          diagnostics: [SdmapSdk.Diagnostic.t()]
        }

  @doc """
  Reads `web.xml` and the context files from the entries of the archive.
  `loc` is the location of diagnostics.
  """
  @spec read(binary(), [Zip.entry()], map()) :: t()
  def read(bytes, entries, loc) do
    by_name = Map.new(entries, &{&1.name, &1})

    case load(bytes, by_name, "WEB-INF/web.xml", loc) do
      {:ok, web} ->
        {prefix, prefix_warnings} = prefix(web, loc)
        {files, file_warnings} = context_files(web, bytes, by_name, loc)
        beans = for {file, root} <- files, bean <- beans(root, file), do: bean
        views = for {_file, root} <- files, view <- views(root), uniq: true, do: view

        %{
          prefix: prefix,
          beans: beans,
          aop: XmlAop.elements(files),
          filters: filters(web),
          views: views,
          diagnostics: prefix_warnings ++ file_warnings
        }

      :missing ->
        %{prefix: "", beans: [], aop: [], filters: [], views: [], diagnostics: []}

      {:error, d} ->
        %{prefix: "", beans: [], aop: [], filters: [], views: [], diagnostics: [d]}
    end
  end

  defp load(bytes, by_name, name, loc) do
    with {:ok, entry} <- Map.fetch(by_name, name),
         {:ok, content} <- read_entry(bytes, entry, loc),
         {:ok, root} <- parse(content, name, loc) do
      {:ok, root}
    else
      :error -> :missing
      {:error, d} -> {:error, d}
    end
  end

  defp read_entry(bytes, entry, loc) do
    case Zip.read(bytes, entry) do
      {:ok, content} ->
        {:ok, content}

      {:error, reason} ->
        {:error, warning(:skipped_entry, "skipped an entry: #{reason}", loc, entry.name)}
    end
  end

  defp parse(content, name, loc) do
    case SdmapXml.parse(content) do
      {:ok, root} -> {:ok, root}
      {:error, problem} -> {:error, warning(:skipped_xml, xml_message(problem), loc, name)}
    end
  end

  defp xml_message(:entity_declaration),
    do: "skipped an XML file that declares entities, which are not expanded"

  defp xml_message(:too_deep), do: "skipped an XML file nested too deeply"
  defp xml_message(:too_many_elements), do: "skipped an XML file with too many elements"
  defp xml_message(:malformed), do: "skipped an XML file that is not well-formed"

  defp warning(code, message, loc, entry),
    do: SdmapSdk.Diagnostic.warning(code, message, Map.put(loc, "entry", entry))

  @doc """
  The beans and aspects of the Spring XML files at `locations`, as an
  `@ImportResource` names them, and of the files these `<import>`. `root`
  is where the classpath of the archive starts: `""` in a plain JAR,
  `BOOT-INF/classes/` with Spring Boot, `WEB-INF/classes/` in a WAR.

  A `classpath:` location is looked up below `root`, and so is one without
  a prefix, except in a WAR, where it is a path of the WAR. A location
  with another prefix (`file:`, a URL) is not read. A file that is not in
  the archive is left out without a warning: the classpath goes on in
  other archives.
  """
  @spec imported(binary(), [Zip.entry()], map(), [String.t()], String.t()) ::
          %{
            beans: [bean()],
            aop: [XmlAop.found()],
            diagnostics: [SdmapSdk.Diagnostic.t()]
          }
  def imported(bytes, entries, loc, locations, root) do
    by_name = Map.new(entries, &{&1.name, &1})

    names =
      for location <- locations,
          location = on_classpath(location, root),
          name <- resolve(location, "", by_name, root),
          Map.has_key?(by_name, name),
          uniq: true,
          do: name

    {files, warnings} = follow(names, bytes, by_name, loc, %{}, [], [], root)

    %{
      beans: for({file, xml} <- files, bean <- beans(xml, file), do: bean),
      aop: XmlAop.elements(files),
      diagnostics: Enum.reject(warnings, &(&1.code == :missing_context_file))
    }
  end

  defp on_classpath(location, root) do
    cond do
      String.starts_with?(location, ["classpath:", "classpath*:"]) -> location
      String.contains?(location, ":") -> nil
      root == @classes -> location
      true -> "classpath:" <> location
    end
  end

  ## Filters

  defp filters(web) do
    dispatchers = web |> dispatchers() |> Enum.map(&elem(&1, 0))
    mappings = SdmapXml.children(web, "filter-mapping")

    for f <- SdmapXml.children(web, "filter"),
        name = SdmapXml.child_text(f, "filter-name"),
        class = SdmapXml.child_text(f, "filter-class"),
        is_binary(name) and is_binary(class) do
      own = Enum.filter(mappings, &(SdmapXml.child_text(&1, "filter-name") == name))

      %{
        class: String.trim(class),
        name: name,
        patterns:
          for(
            m <- own,
            p <- SdmapXml.children(m, "url-pattern"),
            uniq: true,
            do: String.trim(p.text)
          )
          |> Enum.sort(),
        dispatcher:
          Enum.any?(own, fn m ->
            Enum.any?(
              SdmapXml.children(m, "servlet-name"),
              &(String.trim(&1.text) in dispatchers)
            )
          end)
      }
    end
    |> Enum.sort_by(&{&1.name, &1.class})
  end

  ## Servlet prefix

  defp dispatchers(web) do
    for s <- SdmapXml.children(web, "servlet"),
        SdmapXml.child_text(s, "servlet-class") == @dispatcher,
        name = SdmapXml.child_text(s, "servlet-name"),
        is_binary(name),
        do: {name, s}
  end

  defp prefix(web, loc) do
    names = web |> dispatchers() |> Enum.map(&elem(&1, 0))

    patterns =
      for m <- SdmapXml.children(web, "servlet-mapping"),
          SdmapXml.child_text(m, "servlet-name") in names,
          p <- SdmapXml.children(m, "url-pattern"),
          do: p.text

    case patterns do
      [] ->
        {"", []}

      [pattern] ->
        {pattern_prefix(pattern), []}

      several ->
        {"",
         [
           warning(
             :several_dispatcher_mappings,
             "web.xml maps DispatcherServlet to #{length(several)} URL patterns; " <>
               "endpoints are shown without a servlet prefix",
             loc,
             "WEB-INF/web.xml"
           )
         ]}
    end
  end

  @doc """
  The path prefix of a servlet URL pattern.

      iex> SdmapSpring.War.pattern_prefix("/app/*")
      "/app"
      iex> SdmapSpring.War.pattern_prefix("/")
      ""
      iex> SdmapSpring.War.pattern_prefix("*.htm")
      ""
  """
  @spec pattern_prefix(String.t()) :: String.t()
  def pattern_prefix(pattern) do
    if String.starts_with?(pattern, "/") and String.ends_with?(pattern, "/*"),
      do: pattern |> String.trim_trailing("/*"),
      else: ""
  end

  ## Context files

  defp context_files(web, bytes, by_name, loc) do
    root_locations =
      case param(SdmapXml.children(web, "context-param"), "contextConfigLocation") do
        nil -> if loader?(web), do: ["/WEB-INF/applicationContext.xml"], else: []
        value -> split(value)
      end

    servlet_locations =
      for {name, servlet} <- dispatchers(web),
          location <-
            (case param(SdmapXml.children(servlet, "init-param"), "contextConfigLocation") do
               nil -> ["/WEB-INF/#{name}-servlet.xml"]
               value -> split(value)
             end),
          do: location

    names =
      (root_locations ++ servlet_locations)
      |> Enum.flat_map(&resolve(&1, "WEB-INF/", by_name, @classes))
      |> Enum.uniq()

    follow(names, bytes, by_name, loc, %{}, [], [], @classes)
  end

  defp loader?(web),
    do:
      Enum.any?(
        SdmapXml.children(web, "listener"),
        &(SdmapXml.child_text(&1, "listener-class") == @loader)
      )

  defp param(params, name) do
    Enum.find_value(params, fn p ->
      if SdmapXml.child_text(p, "param-name") == name, do: SdmapXml.child_text(p, "param-value")
    end)
  end

  defp split(value), do: String.split(value, [",", ";", " ", "\n", "\t", "\r"], trim: true)

  # Reads the files in order and the files they import, each once, up to
  # @max_files. `root` is where the classpath starts.
  defp follow([], _bytes, _by_name, _loc, _seen, files, warnings, _root),
    do: {Enum.reverse(files), Enum.reverse(warnings)}

  defp follow([name | rest], bytes, by_name, loc, seen, files, warnings, root) do
    cond do
      Map.has_key?(seen, name) ->
        follow(rest, bytes, by_name, loc, seen, files, warnings, root)

      map_size(seen) >= @max_files ->
        message = "only the first #{@max_files} Spring context files are read"
        d = warning(:limit_exceeded, message, loc, name)
        follow([], bytes, by_name, loc, seen, files, [d | warnings], root)

      true ->
        seen = Map.put(seen, name, true)

        case load(bytes, by_name, name, loc) do
          {:ok, xml} ->
            next = imports(xml, name, by_name, root) ++ rest
            follow(next, bytes, by_name, loc, seen, [{name, xml} | files], warnings, root)

          :missing ->
            d = warning(:missing_context_file, "a Spring context file is missing", loc, name)
            follow(rest, bytes, by_name, loc, seen, files, [d | warnings], root)

          {:error, d} ->
            follow(rest, bytes, by_name, loc, seen, files, [d | warnings], root)
        end
    end
  end

  defp imports(xml, name, by_name, root) do
    for i <- descendants(xml, "import"),
        resource = i.attrs["resource"],
        is_binary(resource),
        found <- resolve(resource, Path.dirname(name) <> "/", by_name, root),
        do: found
  end

  # The entry names a location stands for: `classpath:` below `root`, an
  # absolute path from the archive's root, anything else relative to
  # `base`; with `*` and `**`, every matching entry, sorted.
  defp resolve(location, base, by_name, root) do
    path =
      cond do
        String.starts_with?(location, "classpath*:") ->
          root <> trim_slash(String.replace_prefix(location, "classpath*:", ""))

        String.starts_with?(location, "classpath:") ->
          root <> trim_slash(String.replace_prefix(location, "classpath:", ""))

        String.starts_with?(location, "/") ->
          trim_slash(location)

        true ->
          base <> location
      end

    if String.contains?(path, "*") do
      regex = glob(path)
      by_name |> Map.keys() |> Enum.filter(&Regex.match?(regex, &1)) |> Enum.sort()
    else
      [normalize(path)]
    end
  end

  defp trim_slash(path), do: String.trim_leading(path, "/")

  defp normalize(path) do
    path
    |> String.split("/")
    |> Enum.reduce([], fn
      ".", acc -> acc
      "..", [_ | acc] -> acc
      "..", [] -> []
      part, acc -> [part | acc]
    end)
    |> Enum.reverse()
    |> Enum.join("/")
  end

  defp glob(path) do
    pattern =
      path
      |> normalize()
      |> Regex.escape()
      |> String.replace("\\*\\*/", "(?:.*/)?")
      |> String.replace("\\*\\*", ".*")
      |> String.replace("\\*", "[^/]*")

    Regex.compile!("\\A" <> pattern <> "\\z")
  end

  ## Beans

  defp beans(root, file) do
    for b <- descendants(root, "bean"),
        b.ns in @beans_ns,
        class = b.attrs["class"],
        is_binary(class) and class != "" do
      %{
        class: class,
        id: b.attrs["id"],
        names: split(Map.get(b.attrs, "name", "")),
        file: file,
        refs: refs(b),
        keys: keys(b)
      }
    end
  end

  # References of the bean itself, not of beans nested in it.
  defp refs(bean) do
    own =
      for {name, value} <- bean.attrs,
          String.ends_with?(name, "-ref"),
          do: value

    nested =
      for child <- bean.children,
          child.name in ["property", "constructor-arg"],
          ref <- [child.attrs["ref"] | for(r <- descendants(child, "ref"), do: r.attrs["bean"])],
          do: ref

    (own ++ nested) |> Enum.filter(&is_binary/1) |> Enum.uniq() |> Enum.sort()
  end

  defp keys(bean) do
    values =
      Map.values(bean.attrs) ++
        for child <- bean.children,
            child.name in ["property", "constructor-arg"],
            value <- [child.attrs["value"] | for(v <- descendants(child, "value"), do: v.text)],
            do: value

    for value <- values,
        is_binary(value),
        key <- Config.placeholder_keys(value),
        uniq: true,
        do: key
  end

  ## View resolvers

  defp views(root) do
    beans =
      for b <- descendants(root, "bean"),
          b.ns in @beans_ns,
          b.attrs["class"] in @view_resolvers,
          do: {property(b, "prefix") || "", property(b, "suffix") || ""}

    jsps =
      for r <- descendants(root, "view-resolvers"),
          r.ns == @mvc_ns,
          j <- SdmapXml.children(r, "jsp"),
          do: {Map.get(j.attrs, "prefix", "/WEB-INF/"), Map.get(j.attrs, "suffix", ".jsp")}

    for {prefix, suffix} <- beans ++ jsps,
        not String.contains?(prefix <> suffix, "${"),
        do: %{prefix: prefix, suffix: suffix}
  end

  # A property's value: a `p:` attribute, or a `<property>` with a `value`
  # attribute or element.
  defp property(bean, name) do
    case Map.fetch(bean.attrs, name) do
      {:ok, value} ->
        value

      :error ->
        bean.children
        |> Enum.filter(&(&1.name == "property" and &1.attrs["name"] == name))
        |> Enum.find_value(&(&1.attrs["value"] || SdmapXml.child_text(&1, "value")))
    end
  end

  defp descendants(element, name) do
    Enum.flat_map(element.children, fn child ->
      if child.name == name,
        do: [child | descendants(child, name)],
        else: descendants(child, name)
    end)
  end
end
