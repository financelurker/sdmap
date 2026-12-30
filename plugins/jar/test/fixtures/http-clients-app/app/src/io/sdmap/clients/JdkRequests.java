// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URL;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpRequest.BodyPublishers;
import java.net.http.HttpResponse.BodyHandlers;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

/** Requests with the clients of the JDK. */
@Service
public class JdkRequests {
    private final HttpClient http = HttpClient.newHttpClient();

    @Value("${orders.url}")
    private String orders;

    public void send(String order) throws Exception {
        http.send(begun("/send").POST(BodyPublishers.ofString(order)).build(), BodyHandlers.ofString());
    }

    private HttpRequest.Builder begun(String path) {
        return HttpRequest.newBuilder(URI.create(orders + path)).header("Accept", "text/plain");
    }

    public void later() {
        HttpRequest request = HttpRequest.newBuilder().uri(URI.create("http://jdk/later")).build();
        http.sendAsync(request, BodyHandlers.discarding());
    }

    public void either(boolean remove) throws Exception {
        HttpRequest.Builder request = HttpRequest.newBuilder(URI.create("http://jdk/either"));
        if (remove) {
            request.DELETE();
        } else {
            request.method("PATCH", BodyPublishers.noBody());
        }
        http.send(request.build(), BodyHandlers.discarding());
    }

    public void unknown(HttpRequest request) throws Exception {
        http.send(request, BodyHandlers.discarding());
    }

    public void stream() throws IOException {
        new URL("http://localhost:8080/stream").openStream().close();
    }

    public void file() throws IOException {
        new URL("file:/etc/hosts").openStream().close();
    }

    public int put() throws IOException {
        HttpURLConnection connection = (HttpURLConnection) new URL("http://jdk/put").openConnection();
        connection.setRequestMethod("PUT");
        int code = connection.getResponseCode();
        try (InputStream in = connection.getInputStream()) {
            return code + in.read();
        }
    }

    public int written(byte[] body) throws IOException {
        HttpURLConnection connection = (HttpURLConnection) new URL("http", "jdk", "/written").openConnection();
        connection.setDoOutput(true);
        connection.getOutputStream().write(body);
        return connection.getResponseCode();
    }

    /** Asks for nothing, so that nothing is sent. */
    public void opened() throws IOException {
        new URL("http://jdk/opened").openConnection();
    }
}
