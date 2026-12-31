// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.Convert;
import jakarta.persistence.ElementCollection;
import jakarta.persistence.Entity;
import jakarta.persistence.ExcludeSuperclassListeners;
import jakarta.persistence.FetchType;
import jakarta.persistence.Id;
import jakarta.persistence.ManyToOne;
import java.util.HashSet;
import java.util.Locale;
import java.util.Set;
import org.hibernate.envers.Audited;

/**
 * A customer: inherits touch() from Stamped, but not Stamped's listeners;
 * audited, so saving an order must not name its audit table; renamed()
 * runs before an update, as orm.xml says.
 */
@Entity
@Audited
@ExcludeSuperclassListeners
public class Customer extends Stamped {
    @Id
    private long id;

    @Convert(converter = NameConverter.class)
    private String name;

    /** Converted by LocaleConverter, which applies by itself. */
    private Locale language;

    @Convert(disableConversion = true)
    private Locale region;

    /** Loaded when the code first needs more of it than its key. */
    @ManyToOne(fetch = FetchType.LAZY)
    private Order last;

    @ElementCollection private Set<String> tags = new HashSet<>();

    /** A callback that only orm.xml names. */
    void renamed() {}

    long getId() {
        return id;
    }

    Order getLast() {
        return last;
    }

    Set<String> getTags() {
        return tags;
    }
}
