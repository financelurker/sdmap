// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.export;

import java.nio.file.Files;
import java.nio.file.Path;

/** Hands a file on to methods of its own, which may not use it. */
public class HandedFiles {

  private boolean on;

  public void sure() throws Exception {
    surely("/var/handed/sure.txt");
  }

  public void possible() throws Exception {
    perhaps("/var/handed/possible.txt");
  }

  public void both() throws Exception {
    either("/var/handed/both.txt");
  }

  public void caught() {
    tried("/var/handed/caught.txt");
  }

  private void surely(String file) throws Exception {
    Files.writeString(Path.of(file), "a");
  }

  private void perhaps(String file) throws Exception {
    if (on) {
      Files.writeString(Path.of(file), "a");
    }
  }

  private void either(String file) throws Exception {
    if (on) {
      Files.writeString(Path.of(file), "a");
    } else {
      Files.write(Path.of(file), new byte[1]);
    }
  }

  private void tried(String file) {
    try {
      check();
      Files.writeString(Path.of(file), "a");
    } catch (Exception e) {
      on = false;
    }
  }

  private void check() throws Exception {
    if (!on) throw new Exception();
  }
}
