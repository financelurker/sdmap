// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.tool;

import java.util.concurrent.Callable;
import picocli.CommandLine.Option;

// What all commands share: an option, and call(), which runs the
// command's own doCall().
public abstract class BaseCommand implements Callable<Integer> {
    @Option(names = {"-v", "--verbose"})
    boolean verbose;

    @Override
    public Integer call() {
        if (verbose) {
            System.err.println("starting");
        }
        return doCall();
    }

    abstract Integer doCall();
}
