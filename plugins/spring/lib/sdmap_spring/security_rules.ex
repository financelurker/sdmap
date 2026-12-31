# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.SecurityRules do
  @moduledoc """
  The URL rules of Spring Security, as cross-cutting behaviour (see the
  specification's "Cross-cutting behaviour"): for each HTTP endpoint, the
  rule that guards it, as a target of the framework interceptor
  `aspect spring security` (see `SdmapSpring.Aspects`), with
  `phase: before`, `mechanism: pipeline` and `side: in`.

  The rules are read from the code that builds the filter chains, call by
  call in bytecode order. The lambdas it passes and the methods of the
  application that it hands the rules to are read where they stand:

    * a `@Bean` method that returns a `SecurityFilterChain` (a
      `SecurityWebFilterChain` in a reactive application), with
      `securityMatcher(…)` for the requests of the chain and
      `authorizeHttpRequests(…)` for its rules;
    * `configure(HttpSecurity)` of a `WebSecurityConfigurerAdapter`
      (Spring Security 5), with `antMatcher(…)`, `authorizeRequests()`,
      `antMatchers`, `mvcMatchers` and `regexMatchers`;
    * `authorizeExchange(…)` with `pathMatchers` and `anyExchange` in
      WebFlux.

  A matcher (`requestMatchers`, `antMatchers`, `mvcMatchers`,
  `pathMatchers`, optionally with an `HttpMethod`, or `anyRequest`,
  `anyExchange`) opens a rule; the next access call (`permitAll`,
  `hasRole`, `access`, …) closes it. Paths of `web.ignoring()` (a
  `WebSecurityCustomizer` bean, or `configure(WebSecurity)`) have no
  security at all.

  Code that the map cannot read, such as a method of a library or one with
  several implementations, may add any rule where it is handed the rules
  (the warning `unread_security_rules`): the rules after it are heuristic,
  and all of its chain if it is handed the `HttpSecurity`, whose requests
  it may limit.

  Spring takes the first chain whose matcher fits a request (by `@Order`),
  and in it the first rule whose matcher fits. A rule whose patterns cover
  the endpoint (`SdmapSpec.Pattern.covers?/3`) decides; one that only meets
  it (such as `/admin/**` for `/{page}`) may decide, so the search goes
  on. An endpoint gets one link: to the first rule that decides, or else
  to the first that may. The other rules that may apply instead, and
  ignored paths that meet the endpoint (`access: ignored`), are listed in
  Spring's order in the setting `candidates`, each with its `access`,
  `roles` or `authorities`, `pattern` (for a rule of every request, its
  chain's), `method` and `chain`. The link is heuristic if it has
  candidates, if its chain may not take the request, if chains have no
  distinct `@Order`, or if an earlier rule's matcher is computed (the
  warning `unresolved_pattern`).

  The settings under `security`: `access` (`permit_all`, `deny_all`,
  `authenticated`, `anonymous`, `fully_authenticated`, `remember_me`,
  `has_role`, `has_any_role`, `has_authority`, `has_any_authority`,
  `has_ip_address`, or `custom` for `access(…)` and negated rules),
  `roles` or `authorities`, `rule` (the expression of `access(…)` or
  `hasIpAddress(…)`), `method` (the HTTP method the rule is limited to),
  `chain` (the `@Bean` method, if there are several chains),
  `candidates` (see above) and
  `default: true` for the chain that Spring Boot sets up when the
  application defines none (every request `authenticated`).
  """

  alias SdmapJavaArchive.{ClassFile, Descriptor}
  alias SdmapJavaFlow.CallPlaces
  alias SdmapSdk.{Diagnostic, Element}
  alias SdmapSpec.Contract
  alias SdmapSpring.{Beans, Java, PathPatterns, WebAspects}

  @web "org.springframework.security.config.annotation.web."
  @http_security @web <> "builders.HttpSecurity"
  @matcher_configurer @web <> "builders.HttpSecurity$RequestMatcherConfigurer"
  @web_security @web <> "builders.WebSecurity"
  @ignored @web <> "builders.WebSecurity$IgnoredRequestConfigurer"
  @authorize @web <> "configurers.AuthorizeHttpRequestsConfigurer$"
  @expression @web <> "configurers.ExpressionUrlAuthorizationConfigurer$"
  @server "org.springframework.security.config.web.server.ServerHttpSecurity"
  @adapter @web <> "configuration.WebSecurityConfigurerAdapter"
  @customizer @web <> "configuration.WebSecurityCustomizer"
  @rules_customizer "org.springframework.security.config.Customizer"
  @chain "org.springframework.security.web.SecurityFilterChain"
  @web_chain "org.springframework.security.web.server.SecurityWebFilterChain"
  @order "org.springframework.core.annotation.Order"
  @http_method "org.springframework.http.HttpMethod"

  @registries [
    @authorize <> "AuthorizationManagerRequestMatcherRegistry",
    @expression <> "ExpressionInterceptUrlRegistry",
    @server <> "$AuthorizeExchangeSpec"
  ]
  @authorized [
    @authorize <> "AuthorizedUrl",
    @expression <> "AuthorizedUrl",
    @expression <> "MvcMatchersAuthorizedUrl",
    @server <> "$AuthorizeExchangeSpec$Access"
  ]
  @builders [@http_security, @server]

  # What rules are added to: who is handed one of them may add some.
  @handed @builders ++
            @registries ++ @authorized ++ [@matcher_configurer, @web_security, @ignored]
  @handed_descriptors for t <- @handed, do: "L" <> String.replace(t, ".", "/") <> ";"

  # The methods that run a `Customizer` on them.
  @customized ~w(authorizeHttpRequests authorizeRequests authorizeExchange securityMatchers
                 requestMatchers)
  @no_customizing @rules_customizer <> "#withDefaults()"

  # So many methods are read for one chain.
  @max_reads 1_000

  @path_matchers ~w(requestMatchers antMatchers mvcMatchers pathMatchers)
  @computed_matchers ~w(regexMatchers matchers)
  @any_matchers ~w(anyRequest anyExchange)
  @builder_matchers ~w(securityMatcher antMatcher mvcMatcher regexMatcher requestMatcher)

  @access %{
    "permitAll" => "permit_all",
    "denyAll" => "deny_all",
    "authenticated" => "authenticated",
    "anonymous" => "anonymous",
    "fullyAuthenticated" => "fully_authenticated",
    "rememberMe" => "remember_me",
    "hasRole" => "has_role",
    "hasAnyRole" => "has_any_role",
    "hasAuthority" => "has_authority",
    "hasAnyAuthority" => "has_any_authority",
    "hasIpAddress" => "has_ip_address",
    "access" => "custom"
  }

  @typedoc "A link to make: `{\"security\", operation id, options of `SdmapSdk.Aspect.intercepts/3`}`."
  @type target :: {String.t(), SdmapSpec.Id.t(), keyword()}

  @typedoc "What the analysis finds."
  @type result :: %{targets: [target()], diagnostics: [Diagnostic.t()]}

  # A matcher: patterns as {HTTP method or nil, pattern}, every request,
  # one that the code computes, or one that never meets a plain request
  # (such as dispatcherTypeMatchers).
  @typep matcher :: {:patterns, [{String.t() | nil, String.t()}]} | :any | :computed | :none

  @doc """
  The rules that guard the `served` endpoints (see
  `SdmapSpring.WebAspects.served/0`), from the artifact's `classes`; `read`
  gives a class's bytes.
  """
  @spec analyze(Java.t(), [Element.t()], WebAspects.reader(), [WebAspects.served()]) ::
          result()
  def analyze(java, classes, read, served) do
    reactive? = WebAspects.reactive?(java)
    code = code(java, classes, read)
    {chains, chain_warnings} = chains(java, classes, code, reactive?)
    {ignored, ignored_warnings} = ignored(java, classes, code)

    chains =
      cond do
        chains != [] ->
          chains

        WebAspects.boot?(java, classes) and "spring-security-web" in WebAspects.libraries(java) ->
          [default_chain()]

        true ->
          []
      end

    targets =
      if chains == [],
        do: [],
        else: targets(served, chains, ignored)

    diagnostics =
      (chain_warnings ++ ignored_warnings)
      |> Enum.uniq()
      |> Enum.sort_by(&{&1.location["element"], &1.message})

    %{targets: Enum.sort_by(targets, &{elem(&1, 1), &1}), diagnostics: diagnostics}
  end

  ## The code

  # The classes that configure security: the calls of their methods, by
  # method key, in bytecode order, and the methods with code that are
  # handed the rules, by each class that they can be called on and their
  # signature.
  defp code(java, classes, read) do
    handed = :binary.compile_pattern(@handed_descriptors)

    found =
      for class <- classes,
          methods = Java.methods(java, class),
          helpers = Enum.filter(methods, &helper?(&1, handed)),
          helpers != [] or Enum.any?(methods, &configures?(java, &1)),
          do: {class, helpers}

    names = for {class, helpers} <- found, m <- helpers, do: {class.key, Java.method_name(m)}
    targets = Enum.sort(Enum.uniq(names) ++ targets())

    calls =
      for {class, _} <- found,
          {:ok, bytes} <- [read.(class)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: targets)],
          m <- parsed.methods,
          into: %{},
          do: {"#{class.key}##{m.name}#{m.descriptor}", m.addresses}

    bodies =
      for {class, helpers} <- found,
          m <- helpers,
          "abstract" not in m.attributes["access"],
          above <- Java.hierarchy(java, class),
          do: {{above.key, Java.signature(m)}, m}

    %{
      java: java,
      calls: calls,
      bodies: Enum.group_by(bodies, &elem(&1, 0), &elem(&1, 1)),
      handed: handed
    }
  end

  # A method that is handed the rules, or that makes what is run on them.
  defp helper?(method, handed) do
    method.attributes["returns"] == @rules_customizer or
      takes(Java.signature(method), handed) != []
  end

  # What rules a method can add to, by its parameters or by what it makes.
  defp hands(code, method) do
    case takes(Java.signature(method), code.handed) do
      [] -> [hd(@registries)]
      types -> types
    end
  end

  # The types of the parameters that rules are added to.
  defp takes(signature, handed) do
    [parameters | _] = String.split(signature, ")", parts: 2)

    for at <- :binary.matches(parameters, handed),
        do: type(binary_part(parameters, elem(at, 0), elem(at, 1)))
  end

  defp targets do
    chain =
      for(o <- @builders, n <- @builder_matchers, do: {o, n}) ++
        for n <- @path_matchers ++ @computed_matchers, do: {@matcher_configurer, n}

    rules =
      for o <- @registries, n <- @path_matchers ++ @computed_matchers ++ @any_matchers, do: {o, n}

    extra = for o <- @registries, do: {o, "dispatcherTypeMatchers"}
    access = for o <- @authorized, n <- ["not" | Map.keys(@access)], do: {o, n}
    ignored = for n <- @path_matchers ++ @computed_matchers, do: {@ignored, n}
    Enum.sort(chain ++ rules ++ extra ++ access ++ ignored)
  end

  defp type("L" <> name), do: name |> String.trim_trailing(";") |> String.replace("/", ".")
  defp type(_name), do: nil

  defp configures?(java, method) do
    returns = method.attributes["returns"]

    (Beans.bean_method?(java, method) and returns in [@chain, @web_chain, @customizer]) or
      Java.method_name(method) == "configure"
  end

  # What a method that configures security says, with the lambdas and the
  # methods that it hands the rules to.
  defp read(code, method) do
    state = %{
      chain: [],
      chain_computed?: false,
      pending: nil,
      negated?: false,
      rules: [],
      ignored: [],
      computed?: false,
      unread: [],
      within: [],
      read: MapSet.new()
    }

    read(code, method, [], state)
  end

  # Spring takes the first rule that fits, so reading a method again with
  # the same arguments adds nothing, unless it says who may use a pattern
  # that it is handed.
  defp read(code, method, given, state) do
    done = {method.key, given}

    cond do
      state.pending == nil and done in state.read ->
        state

      method.key in state.within or MapSet.size(state.read) >= @max_reads ->
        unread(method.key, hands(code, method), state)

      true ->
        within = state.within
        state = %{state | within: [method.key | within], read: MapSet.put(state.read, done)}
        %{read_nodes(code, method, given, state) | within: within}
    end
  end

  defp read_nodes(code, method, given, state) do
    flow = method.attributes["control_flow"] || %{}
    nodes = flow["nodes"] || []
    places = CallPlaces.read(method)

    sites =
      for site <- code.calls[method.key], node = CallPlaces.node(places, site), into: %{} do
        {elem(node, 0), bind(site, given)}
      end

    ctx = %{code: code, method: method, nodes: List.to_tuple(nodes), sites: sites}

    state =
      nodes
      |> Enum.with_index()
      |> Enum.reduce(state, fn
        {%{"method" => key} = node, at}, state when is_binary(key) ->
          read_node(ctx, node, at, state)

        _, state ->
          state
      end)

    if nodes == [] or flow["truncated"],
      do: unread(method.key, hands(code, method), state),
      else: state
  end

  defp read_node(ctx, node, at, state) do
    site = ctx.sites[at]
    target = target(ctx.code, node)

    cond do
      target != nil ->
        given = if site, do: Enum.zip(site.arguments, site.details), else: []
        read(ctx.code, target, given, state)

      site != nil and not is_map_key(ctx.code.java.classes, elem(site.call, 0)) ->
        read_site(site, state)

      true ->
        unread(node["method"], unread_types(ctx, node), state)
    end
  end

  # The method of the application that a call or a lambda runs, if it is
  # one certain method that has to do with the rules.
  defp target(code, %{"method" => key} = node) do
    [class, signature] = String.split(key, "#", parts: 2)

    case {code.bodies[{class, signature}], node} do
      {[one], _} -> one
      {[_ | _], %{"dispatch" => true}} -> nil
      {nil, %{"lambda" => true}} when is_map_key(code.calls, key) -> Java.method(code.java, key)
      {nil, _} -> nil
      {_, _} -> Java.method(code.java, key)
    end
  end

  # What the call hands to code that is not read, by its parameters or,
  # where these are generic, by what it is given.
  defp unread_types(ctx, node) do
    cond do
      customized?(node) -> if customizer_read?(ctx, node), do: [], else: [customized(node)]
      match?(%{"standard_library" => true}, node) and not functional?(node) -> []
      true -> takes(List.last(ref(node)), ctx.code.handed) ++ given_types(ctx, node)
    end
  end

  defp customized(node) do
    if String.contains?(node["method"], "#authorize"),
      do: hd(@registries),
      else: @matcher_configurer
  end

  defp ref(node), do: String.split(node["method"], "#", parts: 2)

  defp functional?(node), do: String.starts_with?(node["method"], "java.util.function.")

  defp given_types(ctx, node) do
    with [_ | _] = from <- node["from"],
         {:ok, {parameters, _}} <- Descriptor.method(descriptor(ctx.method.key)) do
      for %{"parameter" => i} <- from, type = Enum.at(parameters, i), type in @handed, do: type
    else
      _ -> []
    end
  end

  defp descriptor(key), do: "(" <> (key |> String.split("(", parts: 2) |> List.last())

  defp customized?(node) do
    [class, signature] = ref(node)
    [name | _] = String.split(signature, "(", parts: 2)

    class in @builders and name in @customized and
      String.contains?(signature, "(Lorg/springframework/security/config/Customizer;)")
  end

  # Whether the rules that the call runs are those of a lambda or method
  # that was read where the code makes it.
  defp customizer_read?(ctx, %{"from" => [%{"node" => at}]}) do
    case elem(ctx.nodes, at) do
      %{"method" => @no_customizing <> _} -> true
      %{"method" => _} = made -> target(ctx.code, made) != nil
      _ -> false
    end
  end

  defp customizer_read?(_ctx, _node), do: false

  # Code that is not read may say anything about what it is handed.
  defp unread(_key, [], state), do: state

  defp unread(key, types, state) do
    rules? = Enum.any?(types, &(&1 in (@builders ++ @registries ++ @authorized)))
    chain? = Enum.any?(types, &(&1 in [@matcher_configurer | @builders]))

    %{
      state
      | unread: [key | state.unread],
        chain_computed?: state.chain_computed? or chain?,
        pending: if(rules?, do: nil, else: state.pending),
        rules:
          if(rules?, do: [%{matcher: :computed, settings: %{}} | state.rules], else: state.rules)
    }
  end

  # The call with what the method is given for its parameters.
  defp bind(site, []), do: site

  defp bind(site, given) do
    {arguments, details} =
      Enum.zip(site.arguments, site.details)
      |> Enum.map(fn
        {[{:parameter, i}] = value, detail} -> Enum.at(given, i) || {value, detail}
        {value, {:array, values}} -> {value, {:array, Enum.map(values, &bound(&1, given))}}
        {value, detail} -> {bound(value, given), detail}
      end)
      |> Enum.unzip()

    %{site | arguments: arguments, details: details}
  end

  defp bound(nil, _given), do: nil

  defp bound(value, given) do
    Enum.flat_map(value, fn
      {:parameter, i} = part ->
        case Enum.at(given, i) do
          {[_ | _] = value, nil} -> value
          _ -> [part]
        end

      part ->
        [part]
    end)
  end

  ## Chains

  defp chains(java, classes, code, reactive?) do
    returns = if reactive?, do: @web_chain, else: @chain

    found =
      for class <- classes,
          method <- chain_methods(java, class, returns),
          do: chain(java, class, method, read(code, method))

    multiple? = length(found) > 1
    orders = Enum.frequencies_by(found, & &1.order)

    chains =
      found
      |> Enum.map(fn c ->
        %{c | name: if(multiple?, do: c.name), tied?: orders[c.order] > 1}
      end)
      |> Enum.sort_by(&{&1.order == nil, &1.order, &1.key})

    {chains, Enum.flat_map(found, & &1.warnings)}
  end

  defp chain_methods(java, class, returns) do
    beans =
      Enum.filter(Java.methods(java, class), fn m ->
        Beans.bean_method?(java, m) and m.attributes["returns"] == returns
      end)

    adapter =
      if returns == @chain and @adapter in WebAspects.supertypes(java, class),
        do: Enum.filter(Java.methods(java, class), &configure?(&1, @http_security)),
        else: []

    beans ++ adapter
  end

  defp configure?(method, parameter) do
    Java.method_name(method) == "configure" and
      String.ends_with?(Java.signature(method), "(L#{String.replace(parameter, ".", "/")};)V")
  end

  defp chain(java, class, method, state) do
    adapter? = Java.method_name(method) == "configure"
    order = order(java, if(adapter?, do: class, else: method))

    matcher =
      cond do
        state.chain_computed? -> :computed
        state.chain == [] -> :any
        true -> {:patterns, Enum.reverse(state.chain)}
      end

    %{
      key: method.key,
      name: if(adapter?, do: class.key, else: Java.method_name(method)),
      order: order,
      tied?: false,
      default?: false,
      matcher: matcher,
      rules: Enum.reverse(state.rules),
      warnings: warnings(class, method, state)
    }
  end

  defp default_chain do
    %{
      key: "",
      name: nil,
      order: nil,
      tied?: false,
      default?: true,
      matcher: :any,
      rules: [%{matcher: :any, settings: %{"access" => "authenticated"}}],
      warnings: []
    }
  end

  defp order(java, element) do
    case Java.find(java, Java.annotations(element), @order) do
      [a | _] -> a |> Java.values("value") |> Enum.find(&is_integer/1)
      [] -> nil
    end
  end

  defp read_site(%{call: {owner, name, descriptor}} = site, state) do
    cond do
      chain_matcher?(owner, name) ->
        read_chain_matcher(site, name, descriptor, state)

      owner in @registries ->
        matcher = rule_matcher(site, name, descriptor)
        computed? = state.computed? or matcher == :computed
        %{state | pending: matcher, negated?: false, computed?: computed?}

      owner in @authorized ->
        read_access(site, name, state)

      owner == @ignored ->
        read_ignored(site, name, descriptor, state)

      true ->
        state
    end
  end

  defp read_chain_matcher(site, name, descriptor, state) do
    case matcher(site, name, descriptor) do
      {:patterns, p} -> %{state | chain: Enum.reverse(p, state.chain)}
      _ -> %{state | chain_computed?: true, computed?: true}
    end
  end

  defp read_access(_site, "not", state), do: %{state | negated?: true}
  defp read_access(_site, _name, %{pending: nil} = state), do: state

  defp read_access(site, name, state) do
    rule = %{matcher: state.pending, settings: access(site, name, state.negated?)}
    %{state | pending: nil, negated?: false, rules: [rule | state.rules]}
  end

  defp chain_matcher?(owner, name),
    do:
      (owner in @builders and name in @builder_matchers) or
        (owner == @matcher_configurer and name in (@path_matchers ++ @computed_matchers))

  defp rule_matcher(_site, name, _descriptor) when name in @any_matchers, do: :any
  defp rule_matcher(_site, "dispatcherTypeMatchers", _descriptor), do: :none
  defp rule_matcher(site, name, descriptor), do: matcher(site, name, descriptor)

  @spec matcher(map(), String.t(), String.t()) :: matcher()
  defp matcher(site, name, descriptor) do
    cond do
      name in @computed_matchers or name in ["regexMatcher", "requestMatcher"] ->
        :computed

      String.contains?(descriptor, "Matcher;") ->
        :computed

      true ->
        patterns(site)
    end
  end

  # The patterns of `(String…)`, `(String)` or `(HttpMethod, String…)`;
  # `(HttpMethod)` alone stands for every path.
  defp patterns(site) do
    {method, rest} =
      case {site.arguments, site.details} do
        {[[{:field, {@http_method, constant, _}}] | args], [_ | details]} ->
          {constant, Enum.zip(args, details)}

        {args, details} ->
          {nil, Enum.zip(args, details)}
      end

    texts =
      Enum.flat_map(rest, fn
        {_, {:array, values}} -> Enum.map(values, &text/1)
        {value, _} -> [text(value)]
      end)

    cond do
      Enum.any?(texts, &is_nil/1) -> :computed
      texts == [] and method != nil -> {:patterns, [{method, "/**"}]}
      texts == [] -> :computed
      true -> {:patterns, Enum.map(texts, &{method, &1})}
    end
  end

  defp text([_ | _] = value) do
    if Enum.all?(value, &match?({:text, _}, &1)), do: Enum.map_join(value, &elem(&1, 1))
  end

  defp text(_value), do: nil

  defp access(site, name, negated?) do
    access = @access[name]

    values =
      case {site.arguments, site.details} do
        {_, [{:array, values}]} -> Enum.map(values, &text/1)
        {[value], _} -> [text(value)]
        _ -> []
      end

    values = Enum.reject(values, &is_nil/1)

    settings =
      case access do
        a when a in ~w(has_role has_any_role) -> %{"roles" => values}
        a when a in ~w(has_authority has_any_authority) -> %{"authorities" => values}
        a when a in ~w(custom has_ip_address) -> %{"rule" => List.first(values)}
        _ -> %{}
      end

    if negated?,
      do: %{"access" => "custom", "rule" => "not().#{name}(#{Enum.join(values, ", ")})"},
      else: Map.put(settings, "access", access)
  end

  ## Ignored paths

  defp ignored(java, classes, code) do
    found =
      for class <- classes,
          method <- Java.methods(java, class),
          ignoring?(java, class, method),
          do: {class, method, read(code, method)}

    {for({_, _, state} <- found, p <- Enum.reverse(state.ignored), do: p),
     Enum.flat_map(found, fn {class, method, state} -> warnings(class, method, state) end)}
  end

  defp ignoring?(java, class, method) do
    (Beans.bean_method?(java, method) and method.attributes["returns"] == @customizer) or
      (@adapter in WebAspects.supertypes(java, class) and
         configure?(method, @web_security))
  end

  defp read_ignored(site, name, descriptor, state) do
    case matcher(site, name, descriptor) do
      {:patterns, p} -> %{state | ignored: Enum.reverse(p, state.ignored)}
      _ -> %{state | computed?: true}
    end
  end

  ## Matching

  # The links for the endpoints that a rule guards.
  defp targets(served, chains, ignored) do
    chains = Enum.map(chains, &prepare_chain/1)
    ignored = prepare({:patterns, ignored})
    endpoints = Enum.map(served, &{&1, address(&1)})

    matchers = [ignored | Enum.flat_map(chains, &[&1.matcher | matchers(&1.rules)])]
    lists = for {:patterns, patterns, _methods} <- matchers, do: patterns
    meeting = PathPatterns.meeting(lists, Enum.map(endpoints, &elem(&1, 1)))

    find = finder(chains)

    for {s, address} <- endpoints,
        t <- target(s, address, find.(meeting.patterns[address] || []), ignored, meeting),
        do: t
  end

  # Gives for the patterns that meet an address the chains to ask, in their order:
  # those with one of the patterns and those without any.
  defp finder(chains) do
    places = chains |> Enum.with_index() |> Map.new(fn {chain, place} -> {place, chain} end)
    always = for {place, %{matcher: matcher}} when is_atom(matcher) <- places, do: place

    by_pattern =
      for(
        {place, %{matcher: {:patterns, patterns, _}}} <- places,
        p <- Map.keys(patterns),
        do: {p, place}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    fn met ->
      (always ++ Enum.flat_map(met, &Map.get(by_pattern, &1, [])))
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.map(&places[&1])
    end
  end

  defp address(s), do: Contract.http_address(operation_method(s.operation), s.path)

  defp matchers(rules), do: for({_place, rule} <- rules, do: rule.matcher)

  # A chain with its rules by place, and with the places of the rules of
  # each pattern (`by_pattern`) and of those without patterns (`always`).
  defp prepare_chain(chain) do
    rules =
      for {rule, place} <- Enum.with_index(chain.rules),
          into: %{},
          do: {place, %{rule | matcher: prepare(rule.matcher)}}

    by_pattern =
      for {place, %{matcher: {:patterns, patterns, _}}} <- rules,
          address <- Map.keys(patterns),
          do: {address, place}

    Map.merge(chain, %{
      matcher: prepare(chain.matcher),
      rules: rules,
      by_pattern: Enum.group_by(by_pattern, &elem(&1, 0), &elem(&1, 1)),
      always: for({place, %{matcher: matcher}} when is_atom(matcher) <- rules, do: place)
    })
  end

  # A matcher whose patterns are looked up by address, with the HTTP
  # method of each pattern as written.
  defp prepare({:patterns, list}) do
    methods = for {method, p} <- Enum.reverse(list), method != nil, into: %{}, do: {p, method}
    {:patterns, PathPatterns.new(for {m, p} <- list, do: {rule_address(m, p), p}), methods}
  end

  defp prepare(matcher), do: matcher

  # The link for one endpoint, if a rule guards it.
  defp target(s, address, chains, ignored, meeting) do
    case fits(ignored, address, meeting) do
      :covers ->
        []

      ignored_fit ->
        {chosen, earlier, uncertain?} = choose(steps(chains, address, meeting))

        ignored =
          if ignored_fit == :meets, do: [ignored_candidate(ignored, address, meeting)], else: []

        case chosen do
          nil ->
            []

          step ->
            candidates = ignored ++ Enum.map(earlier, &candidate(&1, address, meeting))
            [link(s, step, uncertain? or candidates != [], candidates)]
        end
    end
  end

  # The rules that meet the address, in Spring's order, as
  # {chain, rule, written pattern, decides?, uncertain?}, up to the
  # first chain that surely takes the request.
  defp steps(chains, address, meeting) do
    Enum.reduce_while(chains, [], &chain_steps(&1, address, meeting, &2))
  end

  defp chain_steps(chain, address, meeting, acc) do
    case chain_fit(chain.matcher, address, meeting) do
      nil ->
        {:cont, acc}

      fit ->
        surely? = fit == :covers and not chain.tied?
        acc = acc ++ rule_steps(chain, address, meeting, surely?)
        if surely?, do: {:halt, acc}, else: {:cont, acc}
    end
  end

  defp chain_fit(:any, _address, _meeting), do: :covers
  defp chain_fit(:computed, _address, _meeting), do: :meets
  defp chain_fit(matcher, address, meeting), do: fits(matcher, address, meeting)

  # The rules without patterns and those with a pattern that meets the
  # address: the others say nothing about it.
  defp rule_steps(chain, address, meeting, surely?) do
    met = Enum.flat_map(meeting.patterns[address] || [], &(chain.by_pattern[&1] || []))
    rules = (chain.always ++ met) |> Enum.uniq() |> Enum.sort() |> Enum.map(&chain.rules[&1])

    {steps, _} =
      Enum.flat_map_reduce(rules, false, fn rule, tainted? ->
        case {rule.matcher, rule_fit(rule.matcher, address, meeting)} do
          {:computed, _} ->
            {[], true}

          {_, nil} ->
            {[], tainted?}

          {_, {fit, written}} ->
            decides? = fit == :covers and surely?
            {[{chain, rule, written, decides?, tainted? or chain.tied?}], tainted?}
        end
      end)

    steps
  end

  defp rule_fit(:any, _address, _meeting), do: {:covers, nil}
  defp rule_fit(:none, _address, _meeting), do: nil
  defp rule_fit(:computed, _address, _meeting), do: nil

  defp rule_fit({:patterns, patterns, _}, address, meeting),
    do: PathPatterns.fit(patterns, address, meeting)

  # The first rule that decides, else the first that meets the address;
  # with the other rules that may apply instead, and whether it is
  # uncertain itself.
  defp choose([]), do: {nil, [], false}

  defp choose(steps) do
    case Enum.find_index(steps, &elem(&1, 3)) do
      nil ->
        [first | rest] = steps
        {first, rest, true}

      i ->
        {earlier, [step | _]} = Enum.split(steps, i)
        {step, earlier, elem(step, 4)}
    end
  end

  # A rule that may apply instead of the chosen one, for the setting
  # `candidates`.
  # A rule for every request names the pattern of its chain.
  defp candidate({chain, rule, written, _decides?, _uncertain?}, address, meeting) do
    pattern =
      case {written, chain.matcher} do
        {nil, {:patterns, _, _} = m} -> elem(rule_fit(m, address, meeting), 1)
        _ -> written
      end

    rule.settings
    |> Map.merge(%{
      "pattern" => pattern,
      "method" => rule_method(rule.matcher, written),
      "chain" => chain.name
    })
    |> Java.settings()
  end

  defp ignored_candidate(ignored, address, meeting) do
    {_, written} = rule_fit(ignored, address, meeting)
    %{"access" => "ignored", "pattern" => written}
  end

  defp fits(matcher, address, meeting) do
    with {fit, _} <- rule_fit(matcher, address, meeting), do: fit
  end

  defp rule_address(method, pattern), do: Contract.http_address(method || "ANY", pattern)

  defp operation_method(operation), do: get_in(operation.attributes, ["http", "method"]) || "ANY"

  defp link(s, {chain, rule, written, _decides?, _uncertain?}, heuristic, candidates) do
    method = rule_method(rule.matcher, written)

    settings =
      rule.settings
      |> Map.merge(%{"method" => method, "chain" => chain.name})
      |> Map.put("default", chain.default? || nil)
      |> Java.settings()

    # In Spring's order: not sorted.
    settings =
      if candidates == [], do: settings, else: Map.put(settings, "candidates", candidates)

    {"security", s.operation.id,
     [
       phase: "before",
       mechanism: "pipeline",
       binding: if(written, do: "pattern", else: "global"),
       side: "in",
       stage: "transport",
       pattern: written,
       order: chain.order,
       heuristic: heuristic,
       settings: %{"security" => settings}
     ]}
  end

  defp rule_method({:patterns, _patterns, methods}, written), do: methods[written]
  defp rule_method(_matcher, _written), do: nil

  defp warnings(class, method, state) do
    computed =
      if state.computed?,
        do: [
          warning(
            :unresolved_pattern,
            class,
            method,
            "has a request matcher that the code computes; the rules after it are heuristic"
          )
        ],
        else: []

    unread =
      for key <- Enum.uniq(state.unread) do
        [name | _] = String.split(key, "(", parts: 2)

        warning(
          :unread_security_rules,
          class,
          method,
          "hands its rules to #{name}, which the map cannot read; the rules after it are heuristic"
        )
      end

    computed ++ unread
  end

  defp warning(code, class, method, text) do
    Diagnostic.warning(
      code,
      "#{class.key}: #{Java.method_name(method)} #{text}",
      %{"source" => class.source, "item" => "artifact", "element" => class.id}
    )
  end
end
