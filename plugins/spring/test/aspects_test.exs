# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.AspectsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmSpring.TestHelper

  alias SdmSdk.{Element, Link}
  alias SdmSpec.CanonicalJson
  alias SdmSpring.Analyzer

  @golden Path.expand("golden/aspects-app.jsonl", __DIR__)
  @a "org.sdm.aspects."
  @tx "aspect spring transaction"
  @enable "org.springframework.transaction.annotation.EnableTransactionManagement"

  defp analyze(elements \\ aspects_app_elements()) do
    {:ok, c} = Analyzer.analyze(aspects_app(elements))
    names = Map.new(elements ++ c.elements, &{&1.id, label(&1)})
    {c, names}
  end

  # The intercepts links, by the label of their target.
  defp intercepts(c, n) do
    for l <- c.links, l.type == "intercepts", into: %{} do
      assert n[l.from] == @tx
      {n[l.to], l.attributes}
    end
  end

  defp proxy(settings, extra \\ %{}) do
    %{"phase" => "around", "mechanism" => "proxy", "binding" => "annotation"}
    |> Map.merge(extra)
    |> then(&if(settings == %{}, do: &1, else: Map.put(&1, "transaction", settings)))
  end

  # Elements without the switch of the configuration class.
  defp without_switch(elements) do
    Enum.map(elements, fn
      %Element{key: @a <> "TxConfig"} = e ->
        annotations = Enum.reject(e.attributes["annotations"], &(&1["type"] == @enable))
        %{e | attributes: Map.put(e.attributes, "annotations", annotations)}

      e ->
        e
    end)
  end

  defp without_spring_tx(elements),
    do:
      Enum.reject(elements, &(&1.type == "library" and &1.attributes["artifact"] == "spring-tx"))

  test "links the transaction interceptor to each place a transaction runs round" do
    {c, n} = analyze()
    ordered = %{"order" => 100}

    assert intercepts(c, n) == %{
             # Every method of the class alike: the class.
             (@a <> "AccountService") => proxy(%{}, ordered),
             # A class default and a method of its own: each method that a
             # proxy reaches, none of the final, static and private ones.
             (@a <> "OrderService#find(J)Ljava/util/Optional;") =>
               proxy(%{"read_only" => true}, ordered),
             (@a <> "OrderService#place(Lorg/sdm/aspects/Order;)Lorg/sdm/aspects/Order;") =>
               proxy(
                 %{
                   "propagation" => "requires_new",
                   "isolation" => "serializable",
                   "timeout" => 5,
                   "rollback_for" => ["java.lang.IllegalStateException"],
                   "manager" => "ordersTx"
                 },
                 ordered
               ),
             # Through the method of its interface.
             (@a <> "ReportService#report()Ljava/lang/String;") =>
               proxy(%{"timeout" => 30}, ordered),
             # A composed annotation, and the Jakarta annotation.
             (@a <> "CatalogService#browse()Ljava/lang/String;") =>
               proxy(%{"read_only" => true}, ordered),
             (@a <> "CatalogService#restock()V") =>
               proxy(
                 %{
                   "propagation" => "mandatory",
                   "rollback_for" => ["java.lang.IllegalArgumentException"]
                 },
                 ordered
               ),
             # Spring Data's own transactions, without order.
             (@a <> "OrderRepository#save(Ljava/lang/Object;)Ljava/lang/Object;") =>
               proxy(%{"implicit" => true}),
             (@a <> "OrderRepository#findById(Ljava/lang/Object;)Ljava/util/Optional;") =>
               proxy(%{"implicit" => true, "read_only" => true}),
             # A method it declares: only through its own annotation.
             (@a <> "OrderRepository#countByIdGreaterThan(J)J") => proxy(%{"timeout" => 10})
           }

    assert c.diagnostics |> Enum.filter(&(&1.code == :aspect_not_enabled)) == []
  end

  test "creates the interceptor in the group aspects of the artifact" do
    {c, _n} = analyze()
    tx = Enum.find(c.elements, &(&1.key == @tx))
    group = Enum.find(c.elements, &(&1.key == "aspects"))

    assert tx.type == "component" and tx.parent == group.id
    assert tx.layers == ["aspects"]
    assert tx.attributes["aspect"] == %{"concerns" => ["transaction"], "mechanism" => "proxy"}
  end

  test "Spring Boot with spring-tx switches transactions on without the annotation" do
    {c, n} = analyze(without_switch(aspects_app_elements()))
    links = intercepts(c, n)

    assert links[@a <> "AccountService"] == proxy(%{})
    assert map_size(links) == 9
  end

  test "warns of annotations that nothing switches on, and links nothing" do
    {c, n} = analyze(aspects_app_elements() |> without_switch() |> without_spring_tx())

    assert intercepts(c, n) == %{}
    refute Enum.any?(c.elements, &(&1.key == @tx))

    assert c.diagnostics
           |> Enum.filter(&(&1.code == :aspect_not_enabled))
           |> Enum.map(&n[&1.location["element"]])
           |> Enum.sort() ==
             Enum.map(~w(AccountService CatalogService OrderService ReportService), &(@a <> &1))
  end

  test "a switch on a configuration class with a profile makes the links heuristic" do
    elements =
      Enum.map(aspects_app_elements(), fn
        %Element{key: @a <> "TxConfig"} = e ->
          profile = %{
            "type" => "org.springframework.context.annotation.Profile",
            "values" => %{"value" => ["tx"]}
          }

          %{e | attributes: Map.update!(e.attributes, "annotations", &(&1 ++ [profile]))}

        e ->
          e
      end)

    {c, n} = analyze(elements)
    links = intercepts(c, n)
    assert links[@a <> "AccountService"]["heuristic"] == true
  end

  test "mode ASPECTJ weaves public methods, final ones too, but not private ones" do
    elements =
      Enum.map(aspects_app_elements(), fn
        %Element{key: @a <> "TxConfig"} = e ->
          annotations =
            Enum.map(e.attributes["annotations"], fn
              %{"type" => @enable} = a ->
                put_in(a, ["values", "mode"], %{
                  "enum" => "org.springframework.context.annotation.AdviceMode",
                  "constant" => "ASPECTJ"
                })

              a ->
                a
            end)

          %{e | attributes: Map.put(e.attributes, "annotations", annotations)}

        e ->
          e
      end)

    {c, n} = analyze(elements)
    links = intercepts(c, n)
    assert links[@a <> "OrderService#archive()V"]["mechanism"] == "weaving"
    refute Map.has_key?(links, @a <> "OrderService#check(Lorg/sdm/aspects/Order;)V")
    refute Map.has_key?(links, @a <> "OrderService#none()Lorg/sdm/aspects/OrderService;")
  end

  test "matches the golden file" do
    {c, _n} = analyze()
    actual = canonical(c)
    if System.get_env("SDM_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDM_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  property "the order of the elements does not change the result" do
    elements = aspects_app_elements()
    expected = canonical(elem(analyze(elements), 0))

    check all(
            shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 10
          ) do
      assert canonical(elem(analyze(shuffled), 0)) == expected
    end
  end

  defp canonical(c) do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- c.diagnostics,
          d.code == :aspect_not_enabled,
          do: %{
            "code" => Atom.to_string(d.code),
            "message" => d.message,
            "location" => d.location
          }

    (elements ++ links ++ diagnostics)
    |> Enum.map_join(&(CanonicalJson.encode!(&1) <> "\n"))
  end
end
