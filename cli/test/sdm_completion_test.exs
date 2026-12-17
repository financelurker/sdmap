# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCompletionTest do
  use ExUnit.Case, async: true

  @shell_dir Path.expand("../shell", __DIR__)
  @completion Path.join(@shell_dir, "sdm-completion.sh")

  @moduletag :tmp_dir

  # Sources the completion in a fresh Bash, completes `line` (the cursor at
  # its end) in `dir` and returns the candidates, sorted.
  defp complete(line, dir, path \\ nil) do
    words =
      if String.ends_with?(line, " "), do: String.split(line) ++ [""], else: String.split(line)

    quoted = Enum.map_join(words, " ", &("'" <> &1 <> "'"))

    script = """
    source '#{@completion}'
    COMP_WORDS=(#{quoted})
    COMP_CWORD=#{length(words) - 1}
    _sdm_complete
    printf '%s\\n' "${COMPREPLY[@]}"
    """

    env = if path, do: [{"PATH", path <> ":" <> System.get_env("PATH")}], else: []
    {out, 0} = System.cmd("bash", ["--norc", "--noprofile", "-c", script], cd: dir, env: env)
    out |> String.split("\n", trim: true) |> Enum.sort()
  end

  test "the completion offers exactly the commands of the CLI", %{tmp_dir: dir} do
    assert complete("sdm ", dir) == Enum.sort(SdmCli.commands())
  end

  test "commands, options and configuration files are completed", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "sdm.json"), "{}")
    File.write!(Path.join(dir, "notes.txt"), "")
    File.mkdir!(Path.join(dir, "conf"))

    assert complete("sdm r", dir) == ["run"]
    assert complete("sdm run --c", dir) == ["--config"]
    assert complete("sdm build -", dir) == ["--config", "--help", "--no-cache", "--verbose"]
    assert complete("sdm acquire -", dir) == ["--config", "--help", "--verbose"]
    assert complete("sdm clean -", dir) == ["--config", "--help"]
    assert complete("sdm cl", dir) == ["clean"]

    assert complete("sdm query ", dir) == [
             "chain",
             "entries",
             "family",
             "find",
             "impact",
             "links",
             "path",
             "show",
             "similar",
             "views"
           ]

    assert complete("sdm query --format json l", dir) == ["links"]
    assert complete("sdm query links x ", dir) == []
    assert complete("sdm query links x --format ", dir) == ["json", "text"]
    assert complete("sdm query links x --direction ", dir) == ["both", "in", "out"]
    assert complete("sdm query find x --l", dir) == ["--limit"]
    assert complete("sdm version -", dir) == ["--help"]
    assert complete("sdm run --config ", dir) == ["conf", "sdm.json"]
    assert complete("sdm --verbose b", dir) == ["build"]
    assert complete("sdm build --config sdm.json --verbose ", dir) == []
    assert complete("sdm diagram ", dir) == ["sequence", "structure"]
    assert complete("sdm diagram --depth 2 s", dir) == ["sequence", "structure"]
    assert complete("sdm diagram --depth 2 st", dir) == ["structure"]
    assert complete("sdm diagram sequence ", dir) == []
    assert complete("sdm diagram sequence x --d", dir) == ["--depth"]

    assert complete("sdm di", dir) == ["diagnose", "diagram"]
    assert complete("sdm diagnose ", dir) == ["map"]
    assert complete("sdm diagnose --seed 7 m", dir) == ["map"]
    assert complete("sdm diagnose map ", dir) == []
    assert complete("sdm diagnose map --seed ", dir) == []
    assert complete("sdm diagnose map --sl", dir) == ["--slowdown"]

    assert complete("sdm diagnose -", dir) == [
             "--browser",
             "--config",
             "--help",
             "--output",
             "--seed",
             "--slowdown",
             "--steps"
           ]

    assert complete("sdm diagram -", dir) == [
             "--config",
             "--depth",
             "--help",
             "--no-cache",
             "--similar",
             "--structures",
             "--verbose",
             "--view"
           ]
  end

  test "--view completes the names of the views from the cache", %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "sdm/cache"))
    File.write!(Path.join(dir, "sdm/cache/views.txt"), "augmented\ncode\n")
    File.mkdir_p!(Path.join(dir, "other/sdm/cache"))
    # Lines that are no view names are left out.
    File.write!(Path.join(dir, "other/sdm/cache/views.txt"), "spring\nBad Name\n$(x)\n\nweb\n")

    assert complete("sdm query entries --view ", dir) == ["augmented", "code"]
    assert complete("sdm query entries --view c", dir) == ["code"]
    assert complete("sdm diagram sequence x --view a", dir) == ["augmented"]

    assert complete("sdm query --config other/sdm.json find x --view ", dir) == ["spring", "web"]
    assert complete("sdm query find x --view w --config other/sdm.json", dir) == []
    assert complete("sdm query find x --config other/sdm.json --view w", dir) == ["web"]
    assert complete("sdm query --view code ", dir) |> Enum.member?("views")
  end

  test "--view asks sdm query views without the file in the cache", %{tmp_dir: dir} do
    bin = Path.join(dir, "bin")
    File.mkdir_p!(bin)
    fake = Path.join(bin, "sdm")

    File.write!(fake, """
    #!/bin/sh
    [ "$1 $2 $3 $4" = "query views --config conf/sdm.json" ] || exit 2
    printf 'main\\tlayers none\\tabstractions none\\nextra\\tlayers a\\tabstractions none\\n'
    """)

    File.chmod!(fake, 0o755)

    assert complete("sdm query entries --config conf/sdm.json --view ", dir, bin) == [
             "extra",
             "main"
           ]

    # Without sdm, nothing.
    assert complete("sdm query entries --view ", dir) == []
  end

  test "help completes the command to explain, once", %{tmp_dir: dir} do
    assert complete("sdm help ", dir) == Enum.sort(SdmCli.commands())
    assert complete("sdm help q", dir) == ["query"]
    assert complete("sdm help query ", dir) == []
  end

  test "the options completed for each command are those its help lists", %{tmp_dir: dir} do
    for command <- SdmCli.commands() -- ["update", "help"] do
      expected = command |> SdmCli.Help.options() |> List.delete("-h") |> Enum.sort()
      assert complete("sdm #{command} --", dir) == expected, command
    end
  end

  test "sdm.sh loads the completion" do
    script = "source '#{Path.join(@shell_dir, "sdm.sh")}'; complete -p sdm"
    assert {"complete -F _sdm_complete sdm\n", 0} = System.cmd("bash", ["--norc", "-c", script])
  end
end
