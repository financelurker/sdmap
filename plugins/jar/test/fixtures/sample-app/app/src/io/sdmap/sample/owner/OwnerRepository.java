// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sample.owner;

import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import org.springframework.stereotype.Repository;

/** Keeps owners in memory. */
@Repository
public class OwnerRepository {
    private final List<Owner> owners = new ArrayList<>();

    public Optional<Owner> findById(long id) {
        return owners.stream().filter(o -> o.id() == id).findFirst();
    }

    public List<Owner> findAll() {
        return List.copyOf(owners);
    }

    public int archiveInactive() {
        owners.replaceAll(o -> new Owner(o.id(), o.name(), Owner.Status.ARCHIVED));
        return owners.size();
    }
}
