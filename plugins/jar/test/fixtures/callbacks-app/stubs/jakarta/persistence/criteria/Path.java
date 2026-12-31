// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package jakarta.persistence.criteria;

import jakarta.persistence.metamodel.SingularAttribute;

/** Placeholder with the real name and method names. */
public interface Path<X> extends Expression<X> {
    <Y> Path<Y> get(String attributeName);

    <Y> Path<Y> get(SingularAttribute<? super X, Y> attribute);
}
