// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.label;

import io.sdmap.shop.catalog.Tag;
import org.springframework.stereotype.Service;

/** The service for tags. */
@Service
public class TagLabelling extends Labelling<Tag, TagLabels> {
    public TagLabelling(TagLabels labels) {
        super(labels);
    }
}
