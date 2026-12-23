// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.tool;

import java.util.concurrent.Callable;
import picocli.CommandLine.Command;

// The program: its commands are the classes in subcommands, down to the
// ones that have none.
@Command(name = "tool", subcommands = {Build.class, Export.class, Remote.class})
public class Tool implements Callable<Integer> {
    public static void main(String[] args) {
        System.exit(new Tool().call());
    }

    @Override
    public Integer call() {
        return 0;
    }
}
