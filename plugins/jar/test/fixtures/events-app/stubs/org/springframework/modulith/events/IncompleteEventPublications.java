// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.modulith.events;

import java.time.Duration;

public interface IncompleteEventPublications {
    void resubmitIncompletePublicationsOlderThan(Duration duration);
}
