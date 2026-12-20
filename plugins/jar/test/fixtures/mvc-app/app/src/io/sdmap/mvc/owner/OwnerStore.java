// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.mvc.owner;

import java.util.ArrayList;
import java.util.Collection;
import java.util.List;

/** Where owners are kept. */
public class OwnerStore {
    public Owner findById(int id) {
        return new Owner();
    }

    public List<Owner> findByLastName(String lastName) {
        return new ArrayList<>();
    }

    public Collection<PetType> petTypes() {
        return new ArrayList<>();
    }

    public void save(Owner owner) {
    }

    public void addVisit(int petId, Visit visit) {
        if (petId < 0) {
            throw new IllegalStateException("no such pet");
        }
    }
}
