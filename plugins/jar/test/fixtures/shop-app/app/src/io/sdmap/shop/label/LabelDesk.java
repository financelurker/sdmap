// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.label;

import io.sdmap.shop.catalog.Tag;
import org.springframework.stereotype.Service;

/** Calls the service. */
@Service
public class LabelDesk {
    private final TagLabelling tags;

    public LabelDesk(TagLabelling tags) {
        this.tags = tags;
    }

    public void write(Tag tag) {
        tags.add(tag);
    }

    public void rewrite(Tag tag) {
        tags.change(tag);
    }

    public void tear(Long id) {
        tags.drop(id);
    }
}
