// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import java.net.URI;
import org.springframework.http.HttpMethod;
import org.springframework.http.RequestEntity;
import org.springframework.stereotype.Service;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestTemplate;

/** Requests whose URL Spring's builders assemble. */
@Service
public class BuiltRequests {
    private final RestTemplate template = new RestTemplate();

    public void path(String size) {
        RestClient client = RestClient.create("http://built:8080/v1");
        client.get().uri(uri -> uri.path("/path").queryParam("size", size).build()).retrieve();
    }

    public void host() {
        RestClient client = RestClient.create("http://built:8080/v1");
        client.get().uri(uri -> uri.host("other").path("/host").build()).retrieve();
    }

    public void entity() {
        URI url = URI.create("http://built/entity");
        template.exchange(RequestEntity.get(url).header("Accept", "text/plain").build(), String.class);
        template.exchange(RequestEntity.post(url).body("a"), String.class);
        template.exchange(new RequestEntity<>("a", HttpMethod.PUT, url), String.class);
    }

    public void computed(String port) {
        template.getForObject("http://built:8080" + port, String.class);
        template.getForObject("http://" + port + "/computed", String.class);
    }
}
