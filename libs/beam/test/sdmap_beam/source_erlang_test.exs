# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.SourceErlangTest do
  use ExUnit.Case, async: true

  alias SdmapBeam.Source
  alias SdmapBeam.Source.ErlangTokens

  doctest SdmapBeam.Source.ErlangTokens

  defp module(body) do
    {:ok, [module], []} = Source.read("src/shop.erl", "-module(shop).\n" <> body <> "\n")
    module
  end

  defp functions(body),
    do: Map.new(module(body).functions, &{"#{&1.name}/#{&1.arity}", &1})

  test "a parameter has the first name that a clause gives it" do
    f =
      functions("""
      place(#order{id = Id}, _Opts) -> Id;
      place(Order, [A, B]) when A; B -> Order;
      place({_, _} = Pair, Opts) -> case Pair of x -> 1; _ -> Opts end.
      ignore(_Reason) -> fun(X) -> X; (_) -> 1 end.
      first({ok, _}) -> ok.
      macro(?PATTERN(a, b) = Found) -> Found.
      none() -> ok.
      """)

    assert f["place/2"].names == ["Order", "Opts"]
    assert f["ignore/1"].names == ["Reason"]
    assert f["first/1"].names == [nil]
    assert f["macro/1"].names == ["Found"]
    assert f["none/0"].names == []
  end

  test "specifications and callbacks have types as written" do
    f =
      functions(~S"""
      -export([add/2]).
      -spec add(Order :: shop_order:t(), [A] | 'Other type') -> {ok, A} when A :: #item{}.
      add(#{}, _) -> ok.
      -spec both(integer()) -> 1..9; (atom()) -> #{a => b, c := <<_:8>>}.
      both(X) -> X.
      -spec timeout() -> ?TIMEOUT.
      timeout() -> 1.
      %% @doc Greets.
      -callback greet(Name :: binary()) -> fun((...) -> ok).
      """)

    assert f["add/2"].names == ["Order", nil]
    assert f["add/2"].parameters == ["shop_order:t()", "[#item{}] | 'Other type'"]
    assert f["add/2"].returns == "{ok, #item{}}"
    assert f["add/2"].exported
    refute f["both/1"].exported
    assert f["both/1"].parameters == ["integer() | atom()"]
    assert f["both/1"].returns == ~S"1..9 | #{a => b, c := <<_:8>>}"
    assert f["timeout/0"].returns == "?TIMEOUT"
    assert %{kind: :callback, names: ["Name"], documentation: "Greets."} = f["greet/1"]
  end

  test "descriptions come from attributes and from EDoc" do
    module =
      module(~S'''
      -moduledoc "The shop.".
      -doc """
      Adds an item.

        More.
      """.
      add(X) -> X.

      %%--------------------
      %% @doc Removes
      %% an item.
      %% @end
      %%--------------------
      -spec remove(atom()) -> ok.
      remove(X) -> X.

      % not a description
      plain() -> ok.
      -doc false.
      hidden() -> ok.
      -deprecated([{plain, 0, "use add/1"}, {hidden, '_'}]).
      ''')

    f = Map.new(module.functions, &{&1.name, &1})
    assert module.documentation == "The shop."
    assert f["add"].documentation == "Adds an item.\n\n  More."
    assert f["remove"].documentation == "Removes\nan item."
    assert f["plain"].documentation == nil
    assert f["plain"].deprecated == "use add/1"
    assert f["hidden"].documentation == nil
    assert f["hidden"].deprecated == true
  end

  test "records have fields and types, and never values" do
    module =
      module("-record(order, {id :: integer(), token = \"s3cret\", 'At' = 1 :: atom()}).")

    assert module.records == [
             %{
               name: "order",
               fields: [
                 %{name: "id", type: "integer()", required: false},
                 %{name: "token", type: nil, required: false},
                 %{name: "At", type: "atom()", required: false}
               ]
             }
           ]
  end

  test "each branch of a condition has its own definition, and a generated file its lines" do
    module =
      module("""
      -ifdef(NEW).
      now(New) -> New.
      -else.
      now(Old) -> Old.
      -endif.
      -file("parser.yrl", 100).
      later() -> ok.
      """)

    assert [{"now", 3, ["New"], true}, {"now", 5, ["Old"], true}, {"later", 101, [], false}] =
             Enum.map(module.functions, &{&1.name, &1.line, &1.names, &1.conditional})
  end

  test "reads on after a declaration that only a macro makes valid" do
    text = "-module(shop).\n-spec f() -> ?A(x) y.\nf() -> ok.\n?TEST(a).\n"
    assert {:ok, [module], [2]} = Source.read("shop.erl", text)
    assert [%{name: "f", parameters: nil}] = module.functions
    assert 4 in module.written
  end

  test "reads old files in Latin-1 and reports others" do
    text = "%% coding: latin-1\n-module(shop).\n%% @doc Gr\xFC\xDFe.\nf() -> ok.\n"
    assert {:ok, [%{functions: [%{documentation: "Grüße."}]}], []} = Source.read("a.erl", text)
    assert Source.read("a.erl", "f() -> \"\xFC\".") == {:error, :encoding}
    assert Source.read("a.erl", "-module(a).\nf() -> \"open.") == {:error, {:syntax, 2}}
  end

  test "hostile files take no time or memory beyond their size" do
    variables = Enum.map_join(1..60, ", ", &"V#{&1} :: {V#{&1 + 1}, V#{&1 + 1}, V#{&1 + 1}}")
    f = functions("-spec f(A) -> A when A :: V1, #{variables}.\nf(A) -> A.")
    assert byte_size(f["f/1"].returns) <= 4_000

    quotes = String.duplicate(~s("""" x\n), 50_000)
    assert {:ok, _, _} = ErlangTokens.read(quotes)
    assert {:error, {1, :open_text}} = ErlangTokens.read(~s("""\n) <> "x\n")
    assert {:ok, _, _} = ErlangTokens.read(String.duplicate("9", 1_000_000))
  end

  # What Erlang's own scanner makes of a text, with names as text.
  defp scanned(text) do
    {:ok, tokens, _} = text |> String.to_charlist() |> :erl_scan.string(1)

    for token <- tokens do
      case token do
        {:var, line, :_} -> {:var, line, :_}
        {kind, line, name} when kind in [:atom, :var] -> {kind, line, Atom.to_string(name)}
        {:string, line, text} -> {:string, line, List.to_string(text)}
        {:char, line, _} -> {:char, line, 0}
        {:float, line, _} -> {:float, line, 0.0}
        other -> other
      end
    end
  end

  test "gives the tokens of Erlang's scanner" do
    text = ~S'''
    f(A, _B, _) when A =:= 1.5e3; A =/= 16#fF -> [$a, $\n, $\s, $\x{41} | 'B c'],
      <<"é\x{41}\101\"", 1:8/little>>, A#r.x, #{a => b, c := d}, x@y, 1_000, 2#101,
      fun m:f/1, A ++ B -- C, 'it\'s', begin ok end, ?X, ??Y, "a" "b", 1..2, X || Y <- Z.
    % end
    h()->ok.
    '''

    {:ok, tokens, _comments} = ErlangTokens.read(text)

    tokens =
      for token <- tokens,
          do:
            if(elem(token, 0) == :atom, do: put_elem(token, 2, "#{elem(token, 2)}"), else: token)

    assert tokens == scanned(text)
  end
end
