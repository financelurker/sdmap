// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shell;

import org.springframework.shell.command.annotation.Command;
import org.springframework.shell.command.annotation.Option;

// Commands of Spring Shell 3: the class's command comes first.
@Command(command = "stream")
public class StreamCommands {
    @Command(command = "create")
    public String create(@Option(longNames = "definition", shortNames = 'd') String definition) {
        return definition;
    }
}
