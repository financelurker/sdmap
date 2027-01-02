# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.SourceElixirTest do
  # Other tests would create atoms meanwhile.
  use ExUnit.Case, async: false

  alias SdmapBeam.Source

  doctest SdmapBeam.Source

  defp modules(text) do
    {:ok, modules, []} = Source.read("lib/a.ex", text)
    modules
  end

  # The functions of a module with this body, by name and arity.
  defp functions(body) do
    [module] = modules("defmodule Shop do\n" <> body <> "\nend")
    Map.new(module.functions, &{"#{&1.name}/#{&1.arity}", &1})
  end

  test "a parameter has the first name that a clause gives it" do
    f =
      functions("""
      def place(%{id: id}, _opts), do: id
      def place(order, []), do: order
      def place([_ | _] = orders, opts) when is_list(opts), do: orders
      def ignore(_reason), do: :ok
      def first({:ok, _}), do: :ok
      def a <~> b, do: {a, b}
      """)

    assert f["place/2"].names == ["order", "opts"]
    assert f["ignore/1"].names == ["reason"]
    assert f["first/1"].names == [nil]
    assert f["<~>/2"].names == ["a", "b"]
  end

  test "a specification names and types parameters" do
    f =
      functions("""
      alias Shop.{Order, Sales.Cart}
      alias Shop.Money, as: M
      @spec add(order :: Order.t(), M.t() | nil, keyword()) :: {:ok, Cart.t()} | {:error, :full}
      def add(%{}, amount, _), do: amount
      @spec map([a], (a -> b)) :: [b] when a: term(), b: var
      def map(list, fun), do: {list, fun}
      @spec both(integer()) :: integer()
      @spec both(atom()) :: %__MODULE__{id: 1..9}
      def both(x), do: x
      """)

    assert f["add/3"].names == ["order", "amount", nil]
    assert f["add/3"].parameters == ["Shop.Order.t()", "Shop.Money.t() | nil", "keyword()"]
    assert f["add/3"].returns == "{:ok, Shop.Sales.Cart.t()} | {:error, :full}"
    assert f["map/2"].parameters == ["[term()]", "(term() -> b)"]
    assert f["map/2"].returns == "[b]"
    assert f["both/1"].parameters == ["integer() | atom()"]
    assert f["both/1"].returns == "integer() | %Shop{id: 1..9}"
  end

  test "a default makes a function with fewer parameters, each with its names" do
    f = functions("def get(a \\\\ 1, b, c \\\\ 2), do: {a, b, c}")
    assert f["get/3"].names == ["a", "b", "c"]
    assert f["get/2"].names == ["a", "b"]
    assert f["get/1"].names == ["b"]
  end

  test "descriptions belong to the next function, and a macro or the compiler completes some" do
    f =
      functions(~S'''
      @doc """
      Adds an item.

        * indented
      """
      @doc since: "1.0", deprecated: "Use put/1"
      def add(x), do: x
      def sub(x), do: x
      @doc "At most #{@max} items"
      def max, do: 1
      @doc false
      def hidden, do: 1
      @deprecated "Use new/0"
      defmacro old, do: 1
      ''')

    assert f["add/1"].documentation == "Adds an item.\n\n  * indented"
    assert f["add/1"].deprecated == "Use put/1"
    assert f["sub/1"].documentation == nil
    assert f["max/0"].documentation == "At most … items"
    assert f["hidden/0"].documentation == nil
    assert %{kind: :macro, deprecated: "Use new/0"} = f["old/0"]
  end

  test "the line is that of the first clause with a body" do
    f = functions("def a(x \\\\ 1)\ndef a(1), do: 1\ndef a(x), do: x\ndefp b, do: 1")
    assert %{line: 3, exported: true} = f["a/1"]
    assert %{line: 5, exported: false} = f["b/0"]
  end

  test "each branch of a condition has its own definition" do
    [module] =
      modules("""
      defmodule Shop do
        if Code.ensure_loaded?(Jason) do
          def json(value), do: value
        else
          def json(other), do: other
        end

        case :os.type() do
          {:unix, _} -> def path(unix), do: unix
          _ -> def path(any), do: any
        end
      end
      """)

    assert [
             {"json", 3, ["value"], true},
             {"json", 5, ["other"], true},
             {"path", 9, ["unix"], true},
             {"path", 10, ["any"], true}
           ] = Enum.map(module.functions, &{&1.name, &1.line, &1.names, &1.conditional})
  end

  test "modules in modules, protocols and implementations have their full names" do
    modules =
      modules("""
      defmodule Shop do
        @moduledoc "The shop."
        defmodule Order do
          defstruct [:id]
        end
        @spec f(Order.t()) :: Elixir.Order.t()
        def f(o), do: o
        defimpl String.Chars, for: [Order, Shop.Cart] do
          def to_string(x), do: x
        end
        defimpl Inspect do
          def inspect(x, _), do: x
        end
      end

      defprotocol Shop.Size do
        @doc "How many."
        def size(value)
      end

      defmodule :raw do
      end
      """)
      |> Map.new(&{&1.name, &1})

    assert modules |> Map.keys() |> Enum.sort() == [
             "Inspect.Shop",
             "Shop",
             "Shop.Order",
             "Shop.Size",
             "String.Chars.Shop.Cart",
             "String.Chars.Shop.Order",
             "raw"
           ]

    assert modules["Shop"].documentation == "The shop."
    assert [%{parameters: ["Shop.Order.t()"], returns: "Order.t()"}] = modules["Shop"].functions
    assert [%{name: "size", documentation: "How many."}] = modules["Shop.Size"].functions
  end

  test "callbacks have names, types and descriptions" do
    f =
      functions("""
      @doc "Greets."
      @callback greet(name :: String.t(), term()) :: String.t()
      @macrocallback shout(Macro.t()) :: Macro.t()
      """)

    assert %{kind: :callback, names: ["name", nil], documentation: "Greets."} = f["greet/2"]
    assert %{kind: :callback, documentation: nil} = f["shout/1"]
  end

  test "the type of the struct types its fields" do
    [module] =
      modules("""
      defmodule Shop.Order do
        @enforce_keys [:id]
        @type id :: integer()
        @type t :: %__MODULE__{id: id(), at: DateTime.t() | nil}
        defstruct [:id, :at, secret: "value"]
      end
      """)

    assert module.fields == [
             %{name: "at", type: "DateTime.t() | nil", required: false},
             %{name: "id", type: "id()", required: true}
           ]
  end

  test "knows the lines that may write functions" do
    [module] =
      modules("""
      defmodule Shop do
        use GenServer
        def a, do: 1
        schema "x" do
          field :id
        end
      end
      """)

    assert Enum.sort(module.written) == [2, 4, 5]
  end

  test "says where a file cannot be parsed, and ignores other files" do
    assert {:error, {:syntax, line}} = Source.read("a.ex", "defmodule A do\n  def (\nend")
    assert is_integer(line)
    assert Source.read("a.ex", <<255, 0>>) == {:error, :encoding}
    assert Source.read("a.txt", "x") == {:ok, [], []}
  end

  test "creates no atoms" do
    text = fn i ->
      functions =
        for n <- 1..200 do
          """
          @spec zq_f#{i}_#{n}(zq_t#{i}_#{n}()) :: :zq_r#{i}_#{n}
          def zq_f#{i}_#{n}(zq_p#{i}_#{n}), do: :zq_b#{i}_#{n}
          """
        end

      "defmodule Zq#{i} do\n#{functions}end"
    end

    modules(text.(1))
    atoms = :erlang.system_info(:atom_count)
    modules(text.(2))
    assert :erlang.system_info(:atom_count) == atoms
  end

  test "hostile files take no time or memory beyond their size" do
    variables = Enum.map_join(1..60, ", ", &"v#{&1}: {v#{&1 + 1}, v#{&1 + 1}, v#{&1 + 1}}")
    aliases = Enum.map_join(1..500, "\n", &"alias B#{&1 - 1}.B#{&1 - 1}, as: B#{&1}")
    many = Enum.map_join(1..5_000, ", ", &"a#{&1} \\\\ 1")

    f =
      functions("""
      @spec f(a) :: a when a: v1, #{variables}
      def f(x), do: x
      #{aliases}
      @spec g() :: B500.t()
      def g, do: 1
      def many(#{many}), do: 1
      """)

    assert byte_size(f["f/1"].returns) <= 4_000
    assert byte_size(f["g/0"].returns) <= 2_000
    assert Map.keys(f) == ["f/1", "g/0"]

    nested = String.duplicate("defmodule A do\n", 3_000) <> String.duplicate("end\n", 3_000)
    assert Enum.all?(modules(nested), &(byte_size(&1.name) <= 1_020))

    deep = String.duplicate("[", 50_000) <> String.duplicate("]", 50_000)
    assert functions("@spec f() :: #{deep}\ndef f, do: 1")["f/0"].returns == deep
  end
end
