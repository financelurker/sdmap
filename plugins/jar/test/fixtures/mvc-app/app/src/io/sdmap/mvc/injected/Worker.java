// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.mvc.injected;

import java.util.concurrent.BlockingQueue;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

/** Takes from the queue that {@link BeanController} puts into. */
@Component
public class Worker {
    Worker(BlockingQueue<String> orders, JdbcTemplate jdbc) {
        new Thread(() -> {
            try {
                while (true) {
                    orders.take();
                    jdbc.update("insert into b_queue values (1)");
                }
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        }).start();
    }
}
