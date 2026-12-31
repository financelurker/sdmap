// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.callbacks;

import com.acme.jobs.Job;
import java.io.File;

/** Nothing tells when the library calls it. */
public class Cleanup implements Job {
    @Override
    public void execute() {
        new File("old").delete();
    }
}
