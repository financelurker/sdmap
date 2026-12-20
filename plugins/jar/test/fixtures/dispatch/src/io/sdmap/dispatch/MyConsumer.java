// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.dispatch;

import java.util.function.Consumer;

/** An interface of the application whose method comes from a library type. */
public interface MyConsumer extends Consumer<String> {}
