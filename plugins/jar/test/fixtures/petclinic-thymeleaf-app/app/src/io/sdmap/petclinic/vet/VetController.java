// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.petclinic.vet;

import org.springframework.stereotype.Controller;
import org.springframework.web.bind.annotation.GetMapping;

/** The list of veterinarians. */
@Controller
public class VetController {
    @GetMapping("/vets.html")
    public String showVetList() {
        return "vets/vetList";
    }
}
