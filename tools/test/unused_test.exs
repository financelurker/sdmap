# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.UnusedTest do
  use ExUnit.Case, async: false

  alias SdmapTools.Unused

  # Compiles `code` as Mix does, not as it does tests, and gives the folder
  # of its modules.
  defp compiled(code, dir) do
    options = for o <- [:debug_info, :docs], do: {o, Code.get_compiler_option(o)}
    on_exit(fn -> Code.compiler_options(options) end)
    Code.compiler_options(debug_info: true, docs: true)
    file = Path.join(dir, "code.ex")
    File.write!(file, code)

    {:ok, modules, _} =
      Kernel.ParallelCompiler.compile_to_path([file], dir, return_diagnostics: true)

    assert modules != []
    [dir]
  end

  @tag :tmp_dir
  test "finds functions that nothing leads to from where the product starts", %{tmp_dir: dir} do
    code = """
    defmodule Mix.Tasks.UnusedTest.Start do
      def run(_args), do: UnusedTest.Code.used()
    end

    defmodule UnusedTest.Behaviour do
      @callback called(term()) :: term()
    end

    defmodule UnusedTest.Code do
      @behaviour UnusedTest.Behaviour
      defmacro a_macro, do: helped()
      def called(x), do: from_callback(x)
      def from_callback(x), do: x
      def helped, do: 1

      def used, do: private()
      defp private, do: Enum.map([1], &captured/1) ++ [defaults(1)]
      def captured(x), do: x

      # The short form is used, which calls the long one.
      def defaults(a, b \\\\ 1, c \\\\ 2), do: {a, b, c}
      # The long form is used, and nothing calls the short ones.
      def long(a, b \\\\ 1), do: {a, b, unused_defaults: 0}

      def alone, do: alone_too()
      def alone_too, do: 2
      def unused_defaults(a, b \\\\ 1), do: {a, b}
    end

    defmodule Mix.Tasks.UnusedTest.Long do
      def run(_args), do: UnusedTest.Code.long(1, 2)
    end
    """

    assert {unused, checked} = code |> compiled(dir) |> Unused.find()

    assert unused == [
             "UnusedTest.Code.alone/0",
             "UnusedTest.Code.alone_too/0",
             "UnusedTest.Code.unused_defaults/2"
           ]

    assert checked > length(unused)
  end

  test "the list of the functions that may stay names each once, without comments" do
    known = Unused.known()
    assert known == Enum.uniq(known)
    assert Enum.all?(known, &(&1 =~ ~r"^Sdmap[\w.]*\.[a-z_]+[?!]?/\d+$"))
  end
end
