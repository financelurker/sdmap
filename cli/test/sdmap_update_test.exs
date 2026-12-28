# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUpdateTest do
  use ExUnit.Case, async: true

  @shell_dir Path.expand("../shell", __DIR__)

  @moduletag :tmp_dir

  @git_env [
    {"GIT_AUTHOR_NAME", "Test"},
    {"GIT_AUTHOR_EMAIL", "test@example.invalid"},
    {"GIT_COMMITTER_NAME", "Test"},
    {"GIT_COMMITTER_EMAIL", "test@example.invalid"},
    {"GIT_CONFIG_GLOBAL", "/dev/null"},
    {"GIT_CONFIG_NOSYSTEM", "1"}
  ]

  # A checkout with the shell files, cloned from a local upstream, and a fake
  # podman that prints its arguments and exits with $FAKE_PODMAN_EXIT.
  setup %{tmp_dir: dir} do
    upstream = Path.join(dir, "upstream")
    checkout = Path.join(dir, "checkout")
    bin = Path.join(dir, "bin")

    git!(["init", "-q", "-b", "main", upstream], dir)
    File.mkdir_p!(Path.join(upstream, "cli/shell"))

    for file <- ["sdmap.sh", "sdmap-completion.sh"] do
      File.cp!(Path.join(@shell_dir, file), Path.join([upstream, "cli/shell", file]))
    end

    git!(["add", "."], upstream)
    git!(["commit", "-q", "-m", "First"], upstream)
    git!(["clone", "-q", upstream, checkout], dir)

    File.mkdir!(bin)
    podman = Path.join(bin, "podman")

    File.write!(podman, """
    #!/bin/sh
    echo "podman output: $*"
    echo "podman error output" >&2
    exit "${FAKE_PODMAN_EXIT:-0}"
    """)

    File.chmod!(podman, 0o755)
    %{upstream: upstream, checkout: checkout, bin: bin}
  end

  defp git!(args, dir) do
    {_, 0} = System.cmd("git", args, cd: dir, env: @git_env, stderr_to_stdout: true)
    :ok
  end

  defp head(dir) do
    {sha, 0} = System.cmd("git", ["rev-parse", "--short", "HEAD"], cd: dir)
    String.trim(sha)
  end

  # Runs `script` in a fresh Bash that sourced sdmap.sh of the checkout and
  # returns {stdout, stderr, exit code}.
  defp bash(ctx, script, env \\ []) do
    out = Path.join(ctx.tmp_dir, "stdout")
    err = Path.join(ctx.tmp_dir, "stderr")

    wrapper = """
    source '#{ctx.checkout}/cli/shell/sdmap.sh'
    {
    #{script}
    } >'#{out}' 2>'#{err}'
    """

    env =
      [{"PATH", ctx.bin <> ":" <> System.get_env("PATH")}, {"SDMAP_ENGINE", "podman"}] ++
        @git_env ++ env

    {_, status} = System.cmd("bash", ["--norc", "--noprofile", "-c", wrapper], env: env)
    {File.read!(out), File.read!(err), status}
  end

  test "is quiet by default and names the new commits", ctx do
    before = head(ctx.checkout)
    File.write!(Path.join(ctx.upstream, "new.txt"), "new\n")
    git!(["add", "."], ctx.upstream)
    git!(["commit", "-q", "-m", "Second"], ctx.upstream)

    {out, err, 0} = bash(ctx, "sdmap update")

    assert out == """
           sdmap update: pulling #{ctx.checkout} ...
           sdmap update: building image sdmap with podman ...
           sdmap update: done (#{before}..#{head(ctx.upstream)})
           """

    assert err == ""
    assert head(ctx.checkout) == head(ctx.upstream)
  end

  test "says when the repository is already up to date", ctx do
    {out, "", 0} = bash(ctx, "sdmap update", [{"SDMAP_IMAGE", "sdmap:debian"}])
    assert out =~ "sdmap update: building image sdmap:debian with podman ...\n"
    assert out =~ "sdmap update: done (already up to date at #{head(ctx.checkout)})\n"
  end

  test "--verbose shows the output of git and the build", ctx do
    for flag <- ["-v", "--verbose"] do
      {out, err, 0} = bash(ctx, "sdmap update #{flag}")
      assert out =~ "Already up to date.\n"
      assert out =~ "podman output: build -t sdmap #{ctx.checkout}\n"
      refute out =~ "podman output: run"
      assert err == "podman error output\n"
    end
  end

  test "passes arguments after its own options to the build", ctx do
    {out, _, 0} = bash(ctx, "sdmap update -v --build-arg BASE=debian -v /a:/b")

    assert out =~
             "podman output: build -t sdmap --build-arg BASE=debian -v /a:/b #{ctx.checkout}\n"

    {out, _, 0} = bash(ctx, "sdmap update --verbose -- -v /a:/b")
    assert out =~ "podman output: build -t sdmap -v /a:/b #{ctx.checkout}\n"
  end

  test "shows the output of a failing step, returns its exit code and does not reload", ctx do
    # sdmap.sh registers the completion of sdmap when it is loaded again.
    script =
      "complete -r sdmap; sdmap update; s=$?; complete -p sdmap >/dev/null 2>&1 && s=99; exit $s"

    {out, err, 3} = bash(ctx, script, [{"FAKE_PODMAN_EXIT", "3"}])

    refute out =~ "done"
    refute out =~ "podman output"

    assert err == """
           podman output: build -t sdmap #{ctx.checkout}
           podman error output
           sdmap update: building image sdmap with podman failed (exit code 3)
           """
  end

  # A fake mix that notes its arguments, folder and MIX_ENV, fails for the task
  # in $FAKE_MIX_FAIL, and builds a release that prints its folder and arguments.
  defp fake_mix(ctx) do
    mix = Path.join(ctx.bin, "mix")

    File.write!(mix, """
    #!/bin/sh
    echo "mix output: $* ($PWD, $MIX_ENV)"
    [ "$1" = "$FAKE_MIX_FAIL" ] && exit 4
    [ "$1" = release ] || exit 0
    mkdir -p _build/prod/rel/sdmap/bin
    printf '#!/bin/sh\necho "release: $PWD: $*"\nexit "${FAKE_RELEASE_EXIT:-0}"\n' > _build/prod/rel/sdmap/bin/sdmap
    chmod +x _build/prod/rel/sdmap/bin/sdmap
    """)

    File.chmod!(mix, 0o755)
  end

  @native {"SDMAP_ENGINE", "native"}

  test "builds the release with the native engine", ctx do
    fake_mix(ctx)

    {out, "", 0} = bash(ctx, "sdmap update", [@native])

    assert out == """
           sdmap update: pulling #{ctx.checkout} ...
           sdmap update: building the release ...
           sdmap update: done (already up to date at #{head(ctx.checkout)})
           """

    {out, "", 0} = bash(ctx, "sdmap update -v -- --quiet", [@native])
    cli = Path.join(ctx.checkout, "cli")

    assert for("mix output: " <> call <- String.split(out, "\n"), do: call) == [
             "local.hex --if-missing --force (#{cli}, prod)",
             "deps.get --only prod --check-locked (#{cli}, prod)",
             "release --overwrite --quiet (#{cli}, prod)"
           ]
  end

  test "a native build that fails stops the update", ctx do
    fake_mix(ctx)
    {out, err, 4} = bash(ctx, "sdmap update", [@native, {"FAKE_MIX_FAIL", "deps.get"}])
    refute out =~ "done"
    refute err =~ "mix output: release"
    assert err =~ "sdmap update: building the release failed (exit code 4)\n"
  end

  test "runs the release in the current folder, where it finds the project itself", ctx do
    fake_mix(ctx)
    project = Path.join(ctx.tmp_dir, "a project")
    below = Path.join(project, "src/main")
    File.mkdir_p!(below)
    run = fn dir, args, env -> bash(ctx, "cd '#{dir}' && sdmap #{args}", [@native | env]) end

    assert {"", "sdmap: the release is not built yet; build it with: sdmap update\n", 127} =
             run.(below, "version", [])

    {_, "", 0} = bash(ctx, "sdmap update", [@native])
    assert run.(below, "help", []) == {"release: #{below}: help\n", "", 0}

    File.write!(Path.join(project, "sdmap.json"), "{}")

    for args <- ["build", "query find x", "server start", "build --config x.json"] do
      assert run.(below, args, []) == {"release: #{below}: #{args}\n", "", 0}
    end

    assert {_, "", 3} = run.(below, "build", [{"FAKE_RELEASE_EXIT", "3"}])
  end

  test "completes the options of update until the first build argument", ctx do
    complete = fn line ->
      script = """
      read -ra COMP_WORDS <<<'#{line}'
      [[ '#{line}' == *' ' ]] && COMP_WORDS+=('')
      COMP_CWORD=$((${#COMP_WORDS[@]} - 1))
      _sdmap_complete
      printf '%s\\n' "${COMPREPLY[@]}"
      """

      {out, "", 0} = bash(ctx, script)
      String.split(out, "\n", trim: true)
    end

    assert complete.("sdmap u") == ["update"]
    assert complete.("sdmap update -") == ["--verbose"]
    assert complete.("sdmap update -v --v") == ["--verbose"]
    assert complete.("sdmap update --build-arg -") == []
  end

  describe "a project of SDMap" do
    @xdg Enum.map(
           ~w(XDG_CONFIG_HOME XDG_CACHE_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_RUNTIME_DIR),
           &{&1, nil}
         )

    # A project in `tmp_dir/src/app`, with config.json of `engine`.
    defp added(ctx, engine) do
      home = Path.join(ctx.tmp_dir, "home")
      root = Path.join(ctx.tmp_dir, "src/app")
      File.mkdir_p!(Path.join(root, "lib/deep"))
      File.mkdir_p!(Path.join(home, ".config/sdmap"))

      File.write!(
        Path.join(home, ".config/sdmap/config.json"),
        ~s({"config_version":"0.1.0","engine":"#{engine}","projects":[{"name":"app","path":"#{root}"}]})
      )

      {[{"HOME", home} | @xdg], home, root}
    end

    test "takes the engine of config.json, unless SDMAP_ENGINE names one", ctx do
      {env, _home, root} = added(ctx, "native")
      env = env ++ [{"SDMAP_ENGINE", nil}]

      assert {"", "sdmap: the release is not built yet; build it with: sdmap update\n", 127} =
               bash(ctx, "cd '#{root}' && sdmap build", env)

      assert {"podman output: run" <> _, _, 0} =
               bash(ctx, "cd '#{root}' && SDMAP_ENGINE=podman sdmap build", env)

      # sdmap init --engine runs with the engine it chooses.
      assert {"podman output: run" <> rest, _, 0} =
               bash(ctx, "cd '#{root}' && sdmap init --engine podman", env)

      assert rest =~ "sdmap init --engine podman"
    end

    test "mounts its folder and the folders of SDMap at their paths", ctx do
      {env, home, root} = added(ctx, "podman")
      File.mkdir_p!(Path.join(home, ".m2/repository"))

      {out, _, 0} = bash(ctx, "cd '#{root}/lib/deep' && sdmap acquire app", env)

      for part <- [
            "-e HOME=#{home}",
            "-e XDG_CONFIG_HOME=#{home}/.config",
            "-e XDG_STATE_HOME=#{home}/.local/state",
            "-w #{root}/lib/deep",
            "-v #{home}/.config/sdmap:#{home}/.config/sdmap",
            "-v #{home}/.cache/sdmap:#{home}/.cache/sdmap",
            "-v #{home}/.local/share/sdmap:#{home}/.local/share/sdmap",
            "-v #{home}/.local/state/sdmap:#{home}/.local/state/sdmap",
            "-v #{root}:#{root}",
            "-v #{home}/.m2/repository:#{home}/.m2/repository:ro"
          ],
          do: assert(out =~ part, part)

      refute out =~ ":/work"

      # Only acquire and run read the local Maven repository.
      {out, _, 0} = bash(ctx, "cd '#{root}' && sdmap build app", env)
      assert out =~ "-v #{root}:#{root}"
      refute out =~ ".m2"

      # The state file of the server of the user is in the state folder,
      # which a container shares with the shell.
      assert {"#{home}/.local/state/sdmap/server.state\n", "", 0} ==
               bash(ctx, "_sdmap_state_file", env)

      runtime = Path.join(ctx.tmp_dir, "run")
      File.mkdir_p!(runtime)
      File.chmod!(runtime, 0o700)
      env = env ++ [{"XDG_RUNTIME_DIR", runtime}, {"SDMAP_ENGINE", "native"}]

      assert {"#{runtime}/sdmap/server.state\n", "", 0} ==
               bash(ctx, "_sdmap_state_file", env)
    end

    test "a command mounts the folders of the maps it names, wherever it runs", ctx do
      {env, home, root} = added(ctx, "podman")
      other = Path.join(ctx.tmp_dir, "src/other")
      File.mkdir_p!(other)
      config = Path.join(home, ".config/sdmap/config.json")
      projects = ~s([{"name":"app","path":"#{root}"},{"name":"other","path":"#{other}"}])
      File.write!(config, ~s({"config_version":"0.1.0","engine":"podman","projects":#{projects}}))
      mounts = &(Regex.scan(~r/-v (\S+):\S+/, &1) |> Enum.map(fn [_, m] -> m end))
      xdg = Enum.map(~w(.config .cache .local/share .local/state), &"#{home}/#{&1}/sdmap")

      {out, _, 0} = bash(ctx, "cd '#{ctx.tmp_dir}' && sdmap run other", env)
      assert mounts.(out) == xdg ++ [other]
      assert out =~ "-w #{ctx.tmp_dir} "
      assert out =~ " sdmap run other\n"

      {out, _, 0} = bash(ctx, "cd '#{other}' && sdmap clean --all", env)
      assert mounts.(out) == xdg ++ [root, other]

      # Unknown names are left to sdmap, which reports them.
      {out, _, 0} = bash(ctx, "cd '#{root}' && sdmap build nope", env)
      assert mounts.(out) == xdg

      # query asks all maps, or those of --map; --config the one of its file.
      {out, _, 0} = bash(ctx, "cd '#{root}/lib' && sdmap query entries", env)
      assert mounts.(out) == xdg ++ [root, other]
      {out, _, 0} = bash(ctx, "cd / && sdmap query entries --map other", env)
      assert mounts.(out) == xdg ++ [other]
      File.write!(Path.join(other, "pipeline.json"), "{}")

      {out, _, 0} =
        bash(ctx, "cd '#{other}' && sdmap query entries --config pipeline.json", env)

      assert mounts.(out) == xdg ++ [other]

      # ls needs only the folders of SDMap.
      {out, _, 0} = bash(ctx, "cd / && sdmap ls", env)
      assert mounts.(out) == xdg
    end

    test "open opens the web map that the container names on the host", ctx do
      {env, _home, root} = added(ctx, "podman")
      index = Path.join(root, "index.html")
      opened = Path.join(ctx.tmp_dir, "opened")

      File.write!(Path.join(ctx.bin, "podman"), """
      #!/bin/sh
      echo "$*" >>'#{ctx.tmp_dir}/calls'
      echo '#{index}'
      """)

      File.write!(Path.join(ctx.bin, "browser"), "#!/bin/sh\necho \"$1\" >'#{opened}'\n")
      File.chmod!(Path.join(ctx.bin, "browser"), 0o755)

      {"", "", 0} = bash(ctx, "cd / && sdmap open app", [{"BROWSER", "browser"} | env])
      assert File.read!(opened) == index <> "\n"

      assert File.read!(Path.join(ctx.tmp_dir, "calls")) =~
               ~r/ -v #{root}:#{root} sdmap open app --print\n$/

      {out, "", 0} = bash(ctx, "cd / && sdmap open app --print", env)
      assert out == index <> "\n"
    end

    test "sdmap add mounts the folder to add", ctx do
      {env, home, _root} = added(ctx, "podman")
      other = Path.join(ctx.tmp_dir, "src/other")
      File.mkdir_p!(other)

      {out, _, 0} = bash(ctx, "cd '#{ctx.tmp_dir}/src/app' && sdmap add --name x ../other", env)
      assert out =~ "-v #{other}:#{other}"
      assert out =~ "-v #{home}/.config/sdmap:#{home}/.config/sdmap"
      assert out =~ "-w #{ctx.tmp_dir}/src/app"
    end
  end

  # The function asks the server, here one that prints the command line.
  @served "_sdmap_served() { printf '%s\\n' \"$*\"; }"

  # In a terminal, which `script` gives; `served` runs without one.
  defp served_in_terminal(ctx, project, args, env) do
    file = Path.join(ctx.tmp_dir, "terminal.sh")

    File.write!(file, """
    source '#{ctx.checkout}/cli/shell/sdmap.sh'
    #{@served}
    cd '#{project}' && sdmap #{args}
    """)

    {out, 0} =
      System.cmd("script", ["-qec", "bash --norc --noprofile '#{file}'", "/dev/null"],
        env: [{"TERM", "xterm"}, {"NO_COLOR", nil} | env]
      )

    out |> String.replace("\r\n", "\n") |> String.trim_trailing("\n")
  end

  defp served(ctx, project, args, env) do
    {out, "", 0} = bash(ctx, "#{@served}\ncd '#{project}' && sdmap #{args}", env)
    String.trim_trailing(out, "\n")
  end

  test "decides the colors of an answer of the server", ctx do
    {env, _home, project} = added(ctx, "podman")

    for args <- [
          "query impact A",
          "query path A B",
          "query --view code impact A",
          "query impact A --color auto",
          "query impact A --color=auto"
        ] do
      assert served_in_terminal(ctx, project, args, env) == args <> " --color always"

      assert served_in_terminal(ctx, project, args, [{"NO_COLOR", "1"} | env]) ==
               args <> " --color never"

      assert served_in_terminal(ctx, project, args, [{"TERM", "dumb"} | env]) ==
               args <> " --color never"

      assert served(ctx, project, args, env) == args <> " --color never"
    end

    # A choice of the user stays, and what has no --color gets none.
    for args <- [
          "query impact A --color always",
          "query impact A --color=never",
          "query impact A --color",
          "query find impact",
          "query --view impact entries",
          "query chain A",
          "diagram sequence A"
        ] do
      assert served_in_terminal(ctx, project, args, env) == args
      assert served(ctx, project, args, env) == args
    end
  end

  test "a build in a container has its outdated server replaced", ctx do
    {env, home, project} = added(ctx, "podman")
    state = Path.join(home, ".local/state/sdmap/server.state")
    calls = Path.join(ctx.tmp_dir, "calls")
    File.mkdir_p!(Path.dirname(state))

    # The build asks for the new server; the old one removes its state file,
    # the new one writes its own.
    File.write!(Path.join(ctx.bin, "podman"), """
    #!/bin/bash
    echo "$*" >>'#{calls}'
    case "$*" in
      *"SDMAP_SERVER=shell sdmap build app"*) echo "$ASKS" >>'#{state}' ;;
      *"server serve"*) [ -n "$FAILS" ] && exit 1; echo token=new >'#{state}' ;;
    esac
    exit 0
    """)

    served = """
    _sdmap_served() {
      [ -z "$GONE" ] && [ -e '#{state}' ] || return 125
      echo "served $*" >>'#{calls}'
      if [ "$2" = stop ]; then rm '#{state}'; else printf 'state     ready\\n'; fi
    }
    """

    build = fn asks, more ->
      File.write!(state, "port=1\ntoken=old\nidle_timeout=5\n")
      File.rm(calls)

      {_, err, 0} =
        bash(ctx, "#{served}\ncd / && sdmap build app", [{"ASKS", asks} | more ++ env])

      {err, File.read!(calls)}
    end

    # Without a new version, the server loads the map again.
    {"", calls} = build.("", [])
    refute calls =~ "server serve"
    assert calls =~ "served server reload app\n"

    {"note: the server now runs this version of SDMap\n", calls} = build.("replace=yes", [])
    assert [_build, _status, _stop, _rm, run, _ready] = String.split(calls, "\n", trim: true)

    # It reads only the folders of SDMap.
    assert run =~
             ~r/^run -d --rm --name sdmap-server --network host .*sdmap server serve --idle-timeout 5$/

    refute run =~ project

    assert File.read!(state) == "token=new\n"

    {err, _} = build.("replace=yes", [{"FAILS", "1"}])
    assert err =~ "[outdated_server]"
    refute File.exists?(state)

    # The state file of a server that is gone.
    {"", calls} = build.("replace=yes", [{"GONE", "1"}])
    refute calls =~ "server serve"
    refute File.exists?(state)
  end
end
