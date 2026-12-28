# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.SecurityRulesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapSpring.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson
  alias SdmapSpring.Analyzer

  @golden Path.expand("golden/security-app.jsonl", __DIR__)
  @golden5 Path.expand("golden/security5-app.jsonl", __DIR__)
  @interceptor "aspect spring security"
  @config "io.sdmap.secure.config.SecurityConfig"
  @staff_config "io.sdmap.secure.config.StaffSecurityConfig"

  defp analyze(input, elements) do
    {:ok, c} = Analyzer.analyze(input)
    names = Map.new(elements ++ c.elements, &{&1.id, label(&1)})
    {c, names}
  end

  defp analyze6(elements \\ security_app_elements()),
    do: analyze(security_app(elements), elements)

  defp analyze5, do: analyze(security5_app(), security5_app_elements())

  # The links of the security interceptor, by the label of their target,
  # without the attributes every one has.
  defp rules(c, n) do
    for l <- c.links, l.type == "intercepts", n[l.from] == @interceptor, into: %{} do
      assert Map.take(l.attributes, ~w(phase mechanism side stage)) == %{
               "phase" => "before",
               "mechanism" => "pipeline",
               "side" => "in",
               "stage" => "transport"
             }

      {n[l.to], Map.drop(l.attributes, ~w(phase mechanism side stage))}
    end
  end

  defp map_elements(elements, fun), do: Enum.map(elements, fun)

  test "the first chain whose matcher covers an endpoint guards it, with its order" do
    {c, n} = analyze6()
    rules = rules(c, n)

    assert rules["POST /api/orders"] == %{
             "binding" => "pattern",
             "pattern" => "/api/orders",
             "order" => 1,
             "security" => %{
               "access" => "has_authority",
               "authorities" => ["orders:write"],
               "method" => "POST",
               "chain" => "api"
             }
           }

    # The POST rule does not meet a GET: anyRequest of the API chain.
    assert rules["GET /api/orders/{id}"] == %{
             "binding" => "global",
             "order" => 1,
             "security" => %{
               "access" => "has_any_role",
               "roles" => ["ADMIN", "USER"],
               "chain" => "api"
             }
           }
  end

  test "rules of the second chain, limited to an HTTP method or not" do
    {c, n} = analyze6()
    rules = rules(c, n)

    assert rules["GET /public/info"] == %{
             "binding" => "pattern",
             "pattern" => "/public/**",
             "order" => 2,
             "security" => %{"access" => "permit_all", "method" => "GET", "chain" => "web"}
           }

    admin = %{
      "binding" => "pattern",
      "pattern" => "/admin/**",
      "order" => 2,
      "security" => %{"access" => "has_role", "roles" => ["ADMIN"], "chain" => "web"}
    }

    assert rules["GET /admin/users"] == admin
    assert rules["POST /admin/purge"] == admin
  end

  test "a computed matcher warns and makes the rules after it heuristic" do
    {c, n} = analyze6()
    rules = rules(c, n)

    authenticated = %{
      "binding" => "global",
      "order" => 2,
      "heuristic" => true,
      "security" => %{"access" => "authenticated", "chain" => "web"}
    }

    # The POST is not GET /public/**, but the regex rule may take it.
    assert rules["POST /public/feedback"] == authenticated
    assert rules["GET /internal/report"] == authenticated

    assert for(d <- c.diagnostics, d.code == :unresolved_pattern, do: n[d.location["element"]]) ==
             [@config]
  end

  test "an endpoint that earlier patterns only meet gets the rule that decides, with candidates" do
    {c, n} = analyze6()

    # The API chain, /public/** and /admin/** may each take a /{page}
    # before anyRequest does: candidates in Spring's order.
    assert rules(c, n)["GET /{page}"] == %{
             "binding" => "global",
             "order" => 2,
             "heuristic" => true,
             "security" => %{
               "access" => "authenticated",
               "chain" => "web",
               "candidates" => [
                 %{
                   "access" => "has_any_role",
                   "roles" => ["ADMIN", "USER"],
                   "pattern" => "/api/**",
                   "chain" => "api"
                 },
                 %{
                   "access" => "permit_all",
                   "method" => "GET",
                   "pattern" => "/public/**",
                   "chain" => "web"
                 },
                 %{
                   "access" => "has_role",
                   "roles" => ["ADMIN"],
                   "pattern" => "/admin/**",
                   "chain" => "web"
                 }
               ]
             }
           }
  end

  # Whether a rule is certain, whom it lets in, and its pattern.
  defp said(rules, endpoint) do
    rule = rules[endpoint]
    security = rule["security"]

    {not Map.has_key?(rule, "heuristic"), security["roles"] || security["access"],
     rule["pattern"]}
  end

  test "rules that methods of the application add stand where these are called" do
    {c, n} = analyze6()
    rules = rules(c, n)

    assert said(rules, "GET /staff/area/desk") == {true, "permit_all", "/staff/area/desk"}
    # The pattern and the role are arguments, the matcher in one case too.
    assert said(rules, "GET /staff/area/keys") == {true, ["ADMIN"], "/staff/area/keys"}
    assert said(rules, "GET /staff/area/vault") == {true, ["ADMIN"], "/staff/area/vault"}
    assert said(rules, "GET /staff/area/plans") == {true, ["PLANNER"], "/staff/area/plans"}
    # A method that is called after the rule that decides changes nothing.
    assert said(rules, "GET /staff/area/lost") == {true, ["USER"], "/staff/area/**"}
    # The method makes the lambda.
    assert said(rules, "GET /staff/made/keys") == {true, ["ADMIN"], "/staff/made/keys"}
    assert said(rules, "GET /staff/made/list") == {true, ["USER"], nil}
  end

  test "code that is not read makes the rules after it heuristic, and warns" do
    {c, n} = analyze6()
    rules = rules(c, n)

    assert said(rules, "GET /staff/vendor/first") == {true, ["ADMIN"], "/staff/vendor/first"}
    assert said(rules, "GET /staff/vendor/second") == {false, ["USER"], nil}
    # Two implementations: neither rule is stated.
    assert said(rules, "GET /staff/shift/plan") == {false, ["USER"], nil}

    warnings = for d <- c.diagnostics, d.code == :unread_security_rules, do: d
    assert Enum.map(warnings, &n[&1.location["element"]]) == [@staff_config, @staff_config]

    assert Enum.map(warnings, & &1.message) == [
             "#{@staff_config}: shift hands its rules to io.sdmap.secure.config.StaffRules#add, " <>
               "which the map cannot read; the rules after it are heuristic",
             "#{@staff_config}: vendor hands its rules to com.partner.PartnerRules#add, " <>
               "which the map cannot read; the rules after it are heuristic"
           ]
  end

  test "a method that calls itself is read once, with a warning" do
    key = @staff_config <> "#desk("

    elements =
      map_elements(security_app_elements(), fn e ->
        if String.starts_with?(e.key, key) do
          update_in(e.attributes["control_flow"]["nodes"], fn nodes ->
            List.insert_at(nodes, -2, %{"kind" => "call", "method" => e.key, "line" => 1})
          end)
        else
          e
        end
      end)

    {c, n} = analyze6(elements)
    assert said(rules(c, n), "GET /staff/area/desk") == {true, "permit_all", "/staff/area/desk"}
    assert said(rules(c, n), "GET /staff/area/keys") == {false, ["ADMIN"], "/staff/area/keys"}
  end

  test "ignored paths have no rule; paths they only meet name them as a candidate" do
    {c, n} = analyze6()
    rules = rules(c, n)
    refute Map.has_key?(rules, "GET /public/assets/{name}")

    assert rules["GET /public/{section}/{file}"] == %{
             "binding" => "pattern",
             "pattern" => "/public/**",
             "order" => 2,
             "heuristic" => true,
             "security" => %{
               "access" => "permit_all",
               "method" => "GET",
               "chain" => "web",
               "candidates" => [%{"access" => "ignored", "pattern" => "/public/assets/**"}]
             }
           }
  end

  test "the URL rules share the interceptor of method security" do
    {c, n} = analyze6()

    assert [interceptor] = for(e <- c.elements, n[e.id] == @interceptor, do: e)
    assert interceptor.name == "Security"

    assert interceptor.attributes["aspect"] == %{
             "concerns" => ["security"],
             "mechanism" => "pipeline"
           }
  end

  test "chains without distinct @Order make all their links heuristic" do
    elements =
      map_elements(security_app_elements(), fn
        %Element{type: "function", key: "io.sdmap.secure.config." <> _} = e ->
          annotations =
            Enum.reject(
              e.attributes["annotations"] || [],
              &(&1["type"] == "org.springframework.core.annotation.Order")
            )

          %{e | attributes: Map.put(e.attributes, "annotations", annotations)}

        e ->
          e
      end)

    {c, n} = analyze6(elements)
    rules = rules(c, n)

    assert rules != %{}
    assert Enum.all?(rules, fn {_, a} -> a["heuristic"] == true and a["order"] == nil end)
    assert rules["POST /api/orders"]["security"]["access"] == "has_authority"
  end

  test "Spring Boot without a chain of its own guards every endpoint with its default chain" do
    elements =
      Enum.reject(security_app_elements(), fn e ->
        String.starts_with?(e.key, "io.sdmap.secure.config.") or
          String.starts_with?(e.key, "io.sdmap.secure.reactive.")
      end)

    {c, n} = analyze6(elements)
    rules = rules(c, n)

    assert map_size(rules) == 20

    assert Enum.uniq(Map.values(rules)) == [
             %{
               "binding" => "global",
               "security" => %{"access" => "authenticated", "default" => true}
             }
           ]

    assert Enum.filter(c.diagnostics, &(&1.code == :unresolved_pattern)) == []
  end

  test "without spring-security-web there is no default chain" do
    elements =
      security_app_elements()
      |> Enum.reject(fn e ->
        String.starts_with?(e.key, "io.sdmap.secure.config.") or
          String.starts_with?(e.key, "io.sdmap.secure.reactive.") or
          (e.type == "library" and String.contains?(e.key, "spring-security-web"))
      end)

    {c, n} = analyze6(elements)
    assert rules(c, n) == %{}
  end

  test "in a reactive application, the WebFlux chain guards the endpoints" do
    elements =
      map_elements(security_app_elements(), fn
        %Element{type: "library"} = e ->
          if String.contains?(e.key, "spring-webmvc"),
            do: %{e | attributes: Map.put(e.attributes, "artifact", "spring-webflux")},
            else: e

        e ->
          e
      end)

    {c, n} = analyze6(elements)
    rules = rules(c, n)

    assert rules["GET /public/info"] == %{
             "binding" => "pattern",
             "pattern" => "/public/**",
             "security" => %{"access" => "permit_all", "method" => "GET"}
           }

    assert rules["POST /admin/purge"] == %{
             "binding" => "pattern",
             "pattern" => "/admin/**",
             "security" => %{"access" => "has_role", "roles" => ["ADMIN"]}
           }

    assert rules["POST /public/feedback"] == %{
             "binding" => "global",
             "security" => %{"access" => "authenticated"}
           }

    # The servlet chains and their warning do not count.
    assert Enum.filter(c.diagnostics, &(&1.code == :unresolved_pattern)) == []
  end

  test "Spring Security 5: rules of WebSecurityConfigurerAdapter in order" do
    {c, n} = analyze5()

    assert rules(c, n) == %{
             "POST /admin/reset" => %{
               "binding" => "pattern",
               "pattern" => "/admin/**",
               "security" => %{
                 "access" => "custom",
                 "method" => "POST",
                 "rule" => "hasRole('ADMIN') and hasIpAddress('10.0.0.0/8')"
               }
             },
             "GET /admin/stats" => %{
               "binding" => "pattern",
               "pattern" => "/admin/**",
               "security" => %{"access" => "has_role", "roles" => ["ADMIN"]}
             },
             "GET /home" => %{
               "binding" => "pattern",
               "pattern" => "/home",
               "security" => %{"access" => "permit_all"}
             },
             "GET /profile" => %{
               "binding" => "global",
               "security" => %{"access" => "authenticated"}
             }
           }
  end

  test "matches the golden files" do
    for {golden, {c, _n}} <- [{@golden, analyze6()}, {@golden5, analyze5()}] do
      actual = canonical(c)
      if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(golden, actual)

      assert actual == File.read!(golden),
             "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
    end
  end

  property "the order of the elements does not change the result" do
    elements = security_app_elements()
    expected = canonical(elem(analyze6(elements), 0))

    check all(
            shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 10
          ) do
      assert canonical(elem(analyze6(shuffled), 0)) == expected
    end
  end

  defp canonical(c) do
    links =
      c.links
      |> Enum.filter(&(&1.type == "intercepts"))
      |> Enum.sort_by(&Link.sort_key/1)
      |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- c.diagnostics,
          d.code == :unresolved_pattern,
          do: %{
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }

    (links ++ diagnostics) |> Enum.map_join(&(CanonicalJson.encode!(&1) <> "\n"))
  end
end
