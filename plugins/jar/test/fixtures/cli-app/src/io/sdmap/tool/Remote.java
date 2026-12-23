// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.tool;

import picocli.CommandLine.Command;
import picocli.CommandLine.Mixin;
import picocli.CommandLine.Option;

// A group: one command is a class, one a method.
@Command(name = "remote", subcommands = {RemoteAdd.class})
public class Remote {
    @Command(name = "list")
    public int list(@Option(names = {"-a", "--all"}) boolean all, @Mixin CacheOptions cache) {
        return all ? 1 : 0;
    }
}
