// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.tool;

import picocli.CommandLine.Option;

// A command run in two steps: doCall() prepares, the subclass's apply()
// exports.
public abstract class BaseExport extends BaseCommand {
    @Option(names = "--target")
    String target;

    @Override
    Integer doCall() {
        String prepared = target == null ? "out" : target;
        return apply(prepared);
    }

    abstract Integer apply(String target);
}
