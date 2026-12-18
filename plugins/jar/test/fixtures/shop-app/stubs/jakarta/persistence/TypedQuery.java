// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence;

import java.util.List;

/** Placeholder with the real name. */
public interface TypedQuery<X> extends Query {
    List<X> getResultList();
}
