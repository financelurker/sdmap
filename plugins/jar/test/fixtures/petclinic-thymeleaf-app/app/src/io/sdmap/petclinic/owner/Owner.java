// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.petclinic.owner;

import java.util.ArrayList;
import java.util.List;

/** An owner of pets, as in the Spring pet clinic. */
public class Owner extends Person {
    private Integer id;

    private String telephone;

    private final List<Pet> pets = new ArrayList<>();

    public Integer getId() {
        return id;
    }

    public void setId(Integer id) {
        this.id = id;
    }

    public String getTelephone() {
        return telephone;
    }

    public List<Pet> getPets() {
        return pets;
    }
}
