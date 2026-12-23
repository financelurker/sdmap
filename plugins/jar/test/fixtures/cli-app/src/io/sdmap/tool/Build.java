// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.tool;

import picocli.CommandLine.Command;
import picocli.CommandLine.Mixin;
import picocli.CommandLine.Option;
import picocli.CommandLine.Parameters;

@Command(name = "build")
public class Build extends BaseCommand {
    @Option(names = {"-o", "--output"})
    String output;

    @Parameters(index = "0")
    String script;

    @Mixin
    CacheOptions cache;

    @Override
    Integer doCall() {
        return compile(script, output, cache.noCache);
    }

    private Integer compile(String script, String output, boolean noCache) {
        return script.length() + (output == null ? 0 : 1) + (noCache ? 1 : 0);
    }
}
