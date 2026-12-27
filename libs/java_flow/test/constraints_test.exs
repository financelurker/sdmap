# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.ConstraintsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaFlow.{Classes, Constraints}
  alias SdmapSdk.Element

  @valid %{"type" => "jakarta.validation.Valid", "values" => %{}}
  @string "java.lang.String"

  defp class(name, attributes \\ %{}) do
    defaults = %{"kind" => "class", "super" => "java.lang.Object", "interfaces" => []}
    Element.new("unit", "app", name, attributes: Map.merge(defaults, attributes))
  end

  defp method(owner, name, parameters, attributes \\ %{}) do
    defaults = %{"kind" => "method", "access" => ["public"], "parameters" => parameters}

    Element.new("function", "app", "#{owner}##{name}(#{Enum.join(parameters, ",")})",
      parent: class(owner).id,
      attributes: Map.merge(defaults, attributes)
    )
  end

  defp a(type, values \\ %{}), do: %{"type" => type, "values" => values}

  # A constraint annotation with its validators, as `{name, checked type}`.
  defp constraint(name, validators, above \\ []) do
    by = for {v, _} <- validators, do: %{"class" => v}

    annotation =
      class(name, %{
        "kind" => "annotation",
        "annotations" => [a("jakarta.validation.Constraint", %{"validatedBy" => by}) | above]
      })

    checks =
      for {v, type} <- validators do
        bridge = method(v, "isValid", ["java.lang.Object", "Context"], %{"access" => ["bridge"]})
        [class(v), method(v, "isValid", [type, "Context"]), bridge]
      end

    [annotation, checks]
  end

  defp field(name, type, annotations, generic \\ nil),
    do: %{"name" => name, "type" => type, "annotations" => annotations, "generic_type" => generic}

  defp index(elements) do
    {functions, units} = elements |> List.flatten() |> Enum.split_with(&(&1.type == "function"))
    units |> Classes.index(functions) |> Constraints.index()
  end

  defp names(checks),
    do: for({m, sure?} <- checks, do: {m.key |> String.split("#") |> hd(), sure?})

  # The checks before a method with these annotations on its parameter.
  defp before(index, annotations, type, groups \\ []) do
    m = method("Shop", "sell", [type], %{"parameter_annotations" => [annotations]})
    names(Constraints.of_method(index, m, groups).before)
  end

  test "a constraint on a parameter, a repeated one, and one that stands on another" do
    index =
      index([
        constraint("Sku", [{"SkuCheck", @string}]),
        constraint("Fine", [], [a("Sku"), a("Fine")]),
        constraint("Both", [{"BothCheck", @string}], [a("Fine")])
      ])

    assert before(index, [a("Sku")], @string) == [{"SkuCheck", true}]

    assert before(index, [a("Sku.List", %{"value" => [a("Sku")]})], @string) == [
             {"SkuCheck", true}
           ]

    assert before(index, [a("Fine")], @string) == [{"SkuCheck", true}]
    assert before(index, [a("Both")], @string) == [{"BothCheck", true}, {"SkuCheck", true}]
    assert before(index, [a("jakarta.validation.constraints.NotNull")], @string) == []
  end

  test "of several validators, the one for the type; each is possible where it is not told" do
    checks = [{"IntCheck", "java.lang.Integer"}, {"TextCheck", "java.lang.CharSequence"}]
    index = index([constraint("Ok", checks)])

    assert before(index, [a("Ok")], @string) == [{"TextCheck", true}]
    assert before(index, [a("Ok")], "Unknown") == [{"IntCheck", false}, {"TextCheck", false}]
  end

  test "an inherited isValid" do
    index =
      index([
        constraint("Ok", [{"Base", @string}]),
        class("Special", %{"super" => "Base"}),
        class("Odd", %{
          "annotations" => [
            a("javax.validation.Constraint", %{"validatedBy" => [%{"class" => "Special"}]})
          ]
        })
      ])

    assert before(index, [a("Odd")], @string) == [{"Base", true}]
  end

  test "the rules of an object: class, fields, getters, super types and nested objects" do
    index =
      index([
        for(
          n <- ~w(OnClass OnField OnGetter OnSuper OnItem Unused),
          do: constraint(n, [{n <> "Check", @string}])
        ),
        class("Base", %{"fields" => [field("b", @string, [a("OnSuper")])]}),
        class("Order", %{
          "super" => "Base",
          "annotations" => [a("OnClass")],
          "fields" => [
            field("s", @string, [a("OnField")]),
            field("items", "java.util.List", [@valid], "java.util.List<Item>"),
            field("other", "Other", [])
          ]
        }),
        method("Order", "getS", [], %{"annotations" => [a("OnGetter")], "returns" => @string}),
        method("Order", "issue", [], %{"annotations" => [a("Unused")], "returns" => @string}),
        class("Item", %{
          "fields" => [field("s", @string, [a("OnItem")]), field("order", "Order", [@valid])]
        }),
        class("Other", %{"fields" => [field("s", @string, [a("Unused")])]})
      ])

    own = ~w(OnClassCheck OnFieldCheck OnGetterCheck OnSuperCheck)

    # Null, it is not looked at; that it holds itself does not matter.
    assert before(index, [@valid], "Order") ==
             for(n <- Enum.sort(["OnItemCheck" | own]), do: {n, false})

    assert index |> Constraints.of_object("Order", nil, []) |> names() ==
             Enum.sort([{"OnItemCheck", false} | for(n <- own, do: {n, true})])

    assert before(index, [], "Order") == []
  end

  test "an object of a class below the declared one" do
    index =
      index([
        constraint("Ok", [{"Check", @string}]),
        class("Payment", %{"kind" => "interface"}),
        class("Card", %{
          "interfaces" => ["Payment"],
          "fields" => [field("s", @string, [a("Ok")])]
        }),
        class("Order", %{"fields" => [field("p", "Payment", [@valid])]})
      ])

    assert index |> Constraints.of_object("Payment", nil, []) |> names() == [{"Check", false}]
    assert index |> Constraints.of_object("Order", nil, []) |> names() == [{"Check", false}]
  end

  test "groups" do
    on = fn groups -> [a("Ok", %{"groups" => for(g <- groups, do: %{"class" => g})})] end

    index =
      index([
        constraint("Ok", [{"Check", @string}]),
        class("Create", %{"kind" => "interface"}),
        class("Special", %{"kind" => "interface", "interfaces" => ["Create"]}),
        class("All", %{
          "kind" => "interface",
          "interfaces" => ["jakarta.validation.groups.Default"]
        })
      ])

    assert before(index, on.([]), @string, ["Create"]) == []
    assert before(index, on.(["Create"]), @string) == []
    assert before(index, on.(["Create"]), @string, ["Create"]) == [{"Check", true}]
    assert before(index, on.(["Create"]), @string, ["Special"]) == [{"Check", true}]
    assert before(index, on.([]), @string, ["All"]) == [{"Check", true}]
    assert before(index, on.(["jakarta.validation.groups.Default"]), @string) == [{"Check", true}]
  end

  test "what a method returns, its parameters together, and an interface's constraints" do
    target =
      a("jakarta.validation.constraintvalidation.SupportedValidationTarget", %{
        "value" => [%{"constant" => "PARAMETERS"}]
      })

    index =
      index([
        constraint("Ok", [{"Check", @string}]),
        constraint("Range", [{"RangeCheck", "java.lang.Object[]"}]),
        class("Marked", %{"annotations" => [target]}),
        method("Marked", "isValid", ["java.lang.Object", "Context"]),
        class("Pair", %{
          "annotations" => [
            a("jakarta.validation.Constraint", %{"validatedBy" => [%{"class" => "Marked"}]})
          ]
        }),
        class("Shop", %{"interfaces" => ["Api"]}),
        class("Api", %{"kind" => "interface"}),
        method("Api", "sell", [@string], %{
          "annotations" => [a("Ok"), a("Range"), a("Pair")],
          "returns" => @string
        })
      ])

    found = Constraints.of_method(index, method("Shop", "sell", [@string]), [])
    assert names(found.before) == [{"Marked", true}, {"RangeCheck", true}]
    assert names(found.after) == [{"Check", true}]
  end

  test "a check that never lets a value pass" do
    rejects? = fn values ->
      nodes = for v <- values, do: %{"kind" => "return", "value" => v}
      flow = %{"control_flow" => %{"nodes" => nodes}}
      check = method("Check", "isValid", [@string, "Context"], flow)
      validated = a("jakarta.validation.Constraint", %{"validatedBy" => [%{"class" => "Check"}]})
      index = index([class("Check"), check, class("Ok", %{"annotations" => [validated]})])

      assert Constraints.rejects?(index, check) == Constraints.rejects?(check)
      Constraints.rejects?(check)
    end

    assert rejects?.([%{"constant" => "0"}, %{"constant" => "0"}])
    refute rejects?.([%{"constant" => "0"}, %{"constant" => "1"}])
    refute rejects?.([%{"parameter" => 0}])
    refute rejects?.([])
  end
end
