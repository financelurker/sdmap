// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shell;

import org.springframework.shell.standard.ShellComponent;
import org.springframework.shell.standard.ShellMethod;
import org.springframework.shell.standard.ShellOption;

// Commands of Spring Shell 2: every parameter is an option.
@ShellComponent
public class TaskCommands {
    @ShellMethod(key = {"task list", "tasks"}, value = "List the tasks")
    public String list(@ShellOption(value = {"-n", "--name"}) String name, boolean all) {
        return all ? "all" : name;
    }

    @ShellMethod("Launch a task")
    public String launchTask(String taskName) {
        return taskName;
    }
}
