// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.petclinic.owner;

import org.springframework.stereotype.Controller;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;

/** Server-rendered owner pages, as in the Spring pet clinic. */
@Controller
public class OwnerController {
    @GetMapping("/owners/find")
    public String initFindForm() {
        return "owners/findOwners";
    }

    @GetMapping("/owners")
    public String processFindForm(String lastName) {
        if (lastName == null || lastName.isEmpty()) {
            return "owners/findOwners";
        }
        return "owners/ownersList";
    }

    @GetMapping("/owners/{ownerId}")
    public String showOwner(@PathVariable("ownerId") int ownerId) {
        return "owners/ownerDetails";
    }

    @GetMapping("/owners/{ownerId}/edit")
    public String initUpdateOwnerForm(@PathVariable("ownerId") int ownerId) {
        return "owners/createOrUpdateOwnerForm";
    }

    @PostMapping("/owners/{ownerId}/edit")
    public String processUpdateOwnerForm(@PathVariable("ownerId") int ownerId, boolean hasErrors) {
        if (hasErrors) {
            return "owners/createOrUpdateOwnerForm";
        }
        return "redirect:/owners/{ownerId}";
    }
}
