// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.petclinic.owner;

import java.util.List;

/** Where owners are kept; a stand-in for a repository. */
public class OwnerStore {
    public Owner findById(int id) {
        return new Owner();
    }

    public List<Owner> findByLastName(String lastName) {
        return List.of();
    }

    public void save(Owner owner) {
    }
}
