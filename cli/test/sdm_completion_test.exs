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
    _sdm_complete 2>/dev/null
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

    assert complete("sdm build -", dir) == [
             "--config",
             "--details",
             "--help",
             "--no-cache",
             "--verbose"
           ]

    assert complete("sdm acquire -", dir) == ["--config", "--details", "--help", "--verbose"]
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

  # Completes `line` (the cursor at its end) as Bash would, with COMP_LINE
  # and COMP_POINT; `words` are COMP_WORDS, split as Bash splits them (at
  # a colon, for example). Returns the candidates in their order.
  defp complete_line(line, words, dir, path) do
    quoted = Enum.map_join(words, " ", &("'" <> String.replace(&1, "'", ~S('\'')) <> "'"))

    script = """
    source '#{@completion}'
    COMP_LINE="$1"
    COMP_POINT=${#COMP_LINE}
    COMP_WORDS=(#{quoted})
    COMP_CWORD=#{length(words) - 1}
    _sdm_complete 2>/dev/null
    printf '%s\n' "${COMPREPLY[@]}"
    """

    {out, 0} =
      System.cmd("bash", ["--norc", "--noprofile", "-c", script, "bash", line],
        cd: dir,
        env: [{"PATH", path <> ":/usr/bin:/bin"}]
      )

    String.split(out, "\n", trim: true)
  end

  # A stand-in for the installed sdm: it notes its arguments and answers
  # sdm query complete.
  defp fake_sdm(dir) do
    bin = Path.join(dir, "bin")
    File.mkdir_p!(bin)
    fake = Path.join(bin, "sdm")

    File.write!(fake, """
    #!/bin/sh
    printf '%s\n' "$*" >> "$(dirname "$0")/calls"
    [ "$1 $2" = "query complete" ] || exit 2
    case "$3" in
      own*) printf 'OwnerController\nOwnerService\n' ;;
      "new C"* | "new c"*) printf 'new CleanupJob()\n' ;;
      org*) printf 'org.x.A\norg.x.B\n# 300 results, showing 2; common prefix:\torg.x.\n' ;;
      O) printf 'Owner\n# 300 results, showing 1; common prefix:\to\n' ;;
      class:*) printf 'class:org.x.Foo\n' ;;
      it*) printf "it's\n" ;;
    esac
    """)

    File.chmod!(fake, 0o755)
    {bin, Path.join(bin, "calls")}
  end

  defp calls(file), do: if(File.exists?(file), do: File.read!(file), else: "")

  test "the element of a query or diagram is completed by sdm query complete", %{tmp_dir: dir} do
    {bin, calls} = fake_sdm(dir)
    words = &(String.split(&1) ++ if(String.ends_with?(&1, " "), do: [""], else: []))
    complete = fn line -> complete_line(line, words.(line), dir, bin) end

    assert complete.("sdm query impact own") == ["OwnerController", "OwnerService"]
    assert calls(calls) == "query complete own\n"

    for line <- [
          "sdm query show own",
          "sdm query links own",
          "sdm query chain own",
          "sdm query similar own",
          "sdm query family own",
          "sdm query path own",
          "sdm query path own own",
          "sdm --verbose query --format json impact --depth 2 own",
          "sdm diagram sequence own",
          "sdm diagram structure own"
        ] do
      assert complete.(line) == ["OwnerController", "OwnerService"], line
    end

    # --view and --config go with it.
    File.rm!(calls)
    assert complete.("sdm query impact --view code own") == ["OwnerController", "OwnerService"]

    assert complete.("sdm --config conf/sdm.json diagram sequence own") ==
             ["OwnerController", "OwnerService"]

    assert calls(calls) ==
             "query complete own --view code\nquery complete own --config conf/sdm.json\n"

    # Not where no element goes.
    File.rm!(calls)

    for line <- [
          "sdm query find own",
          "sdm query impact own own",
          "sdm query path own own own",
          "sdm query views own",
          "sdm query impact x --limit own",
          "sdm diagram own",
          "sdm build own"
        ] do
      assert complete.(line) == [], line
    end

    assert calls(calls) == ""
    assert complete.("sdm query impact x --l") == ["--limit"]
    assert complete.("sdm query impact --format j") == ["json"]
    assert complete.("sdm query i") == ["impact"]
  end

  test "references are inserted as the shell needs them", %{tmp_dir: dir} do
    {bin, _calls} = fake_sdm(dir)

    # Escaped, or in the quotes the word opened.
    assert complete_line("sdm query show new\\ C", ["sdm", "query", "show", "new\\ C"], dir, bin) ==
             ["new\\ CleanupJob\\(\\)"]

    assert complete_line("sdm query show 'new C", ["sdm", "query", "show", "'new C"], dir, bin) ==
             ["'new CleanupJob()"]

    assert complete_line(
             ~S(sdm query show "new C),
             ["sdm", "query", "show", ~S("new C)],
             dir,
             bin
           ) ==
             [~S{"new CleanupJob()}]

    assert complete_line("sdm query show it", ["sdm", "query", "show", "it"], dir, bin) ==
             [~S(it\'s)]

    # Bash ends a word at a colon: only what follows it is replaced.
    assert complete_line(
             "sdm query show class:o",
             ["sdm", "query", "show", "class", ":", "o"],
             dir,
             bin
           ) ==
             ["org.x.Foo"]

    # Too many to list: as far as they all agree, if that is further.
    assert complete_line("sdm query show org", ["sdm", "query", "show", "org"], dir, bin) ==
             ["org.x."]

    assert complete_line("sdm query show O", ["sdm", "query", "show", "O"], dir, bin) == []
  end

  test "without sdm, elements are not completed", %{tmp_dir: dir} do
    empty = Path.join(dir, "empty")
    File.mkdir_p!(empty)
    assert complete_line("sdm query show own", ["sdm", "query", "show", "own"], dir, empty) == []
  end

  test "the function of sdm.sh answers too, with a hint once", %{tmp_dir: dir} do
    # Without a map server, the function of sdm.sh starts a container.
    script = """
    source '#{@completion}'
    sdm() { echo "started: $*" >&2; [ "$1 $2 $3" = "query complete own" ] && echo OwnerService; }
    COMP_LINE='sdm query show own'
    COMP_POINT=${#COMP_LINE}
    COMP_WORDS=(sdm query show own)
    COMP_CWORD=3
    _sdm_complete
    _sdm_complete
    printf '%s\n' "${COMPREPLY[@]}"
    """

    {out, 0} =
      System.cmd("bash", ["--norc", "--noprofile", "-c", script], cd: dir, stderr_to_stdout: true)

    # The hint comes once, then the line again; what sdm writes to standard
    # error stays off the terminal.
    assert out ==
             "\nsdm: without the map server, completing elements is slow: " <>
               "sdm map-server start\nsdm query show own" <> "OwnerService\n"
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
