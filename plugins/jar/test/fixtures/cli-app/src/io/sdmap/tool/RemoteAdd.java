// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.tool;

import picocli.CommandLine.Command;
import picocli.CommandLine.Option;

@Command(name = "add")
public class RemoteAdd implements Runnable {
    @Option(names = "--url")
    String url;

    @Override
    public void run() {
        System.out.println(url);
    }
}
