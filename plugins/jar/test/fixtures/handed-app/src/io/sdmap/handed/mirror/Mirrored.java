// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed.mirror;

import java.util.concurrent.CompletableFuture;

/** Completes the future in its field by reflection. */
class Mirrored {
  private final CompletableFuture<String> mirrored = new CompletableFuture<>();

  void open() {
    mirrored.thenRun(() -> work());
  }

  @SuppressWarnings("unchecked")
  void finish() throws ReflectiveOperationException {
    var field = Mirrored.class.getDeclaredField("mirrored");
    ((CompletableFuture<String>) field.get(this)).complete("a");
  }

  private void work() {}
}
