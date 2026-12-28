// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.files.catalog;

import org.springframework.core.io.FileSystemResource;

/** Hands a location on to methods of its own, which may not use it. */
public class HandedResources {

  private boolean on;

  public void sure() throws Exception {
    surely("/var/handed/sure.csv");
  }

  public void possible() throws Exception {
    perhaps("/var/handed/possible.csv");
  }

  public void both() throws Exception {
    either("/var/handed/both.csv");
  }

  public void caught() {
    tried("/var/handed/caught.csv");
  }

  private void surely(String file) throws Exception {
    new FileSystemResource(file).getInputStream();
  }

  private void perhaps(String file) throws Exception {
    if (on) {
      new FileSystemResource(file).getInputStream();
    }
  }

  private void either(String file) throws Exception {
    if (on) {
      new FileSystemResource(file).getInputStream();
    } else {
      new FileSystemResource(file).getInputStream().close();
    }
  }

  private void tried(String file) {
    try {
      check();
      new FileSystemResource(file).getInputStream();
    } catch (Exception e) {
      on = false;
    }
  }

  private void check() throws Exception {
    if (!on) throw new Exception();
  }
}
