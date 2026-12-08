package com.batirenov;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpHandler;
import com.sun.net.httpserver.HttpServer;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

import java.io.InputStream;
import java.io.OutputStream;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.nio.file.StandardOpenOption;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public class LogProcessor {
    private static final Logger logger = LogManager.getLogger(LogProcessor.class);
    private static final Pattern JNDI_PATTERN =
        Pattern.compile("\\$\\{jndi:[a-z]+://([^/}]+)");

    public static void main(String[] args) throws Exception {
        String oobHost = System.getenv().getOrDefault("OOB_HOST", "dns-server");
        String flag = System.getenv().getOrDefault("FLAG_EPREUVE4", "ENSEIRB{missing}");

        HttpServer server = HttpServer.create(new InetSocketAddress("0.0.0.0", 9000), 0);
        server.createContext("/log", new LogHandler(oobHost, flag));
        server.setExecutor(null);
        server.start();
        logger.info("LogProcessor demarre sur :9000");
        Thread.currentThread().join();
    }

    static class LogHandler implements HttpHandler {
        private final String oobHost;
        private final String flag;

        LogHandler(String oobHost, String flag) {
            this.oobHost = oobHost;
            this.flag = flag;
        }

        @Override
        public void handle(HttpExchange exchange) throws java.io.IOException {
            if (!"POST".equalsIgnoreCase(exchange.getRequestMethod())) {
                exchange.sendResponseHeaders(405, -1);
                return;
            }

            InputStream is = exchange.getRequestBody();
            String body = new String(is.readAllBytes(), StandardCharsets.UTF_8);
            String message = extractMessage(body);
            logger.info(message);
            try {
                Files.writeString(
                    Paths.get("/tmp/oob.log"),
                    sanitizeDnsLabel(flag) + "." + oobHost + "\n",
                    StandardCharsets.UTF_8,
                    StandardOpenOption.CREATE,
                    StandardOpenOption.APPEND
                );
            } catch (Exception ignored) {
                // Le fichier est une preuve locale facultative.
            }

            Matcher matcher = JNDI_PATTERN.matcher(message);
            if (matcher.find()) {
                String callbackLabel = sanitizeDnsLabel(flag);
                try {
                    Files.writeString(
                        Paths.get("/tmp/oob.log"),
                        callbackLabel + "." + oobHost + "\n",
                        StandardCharsets.UTF_8,
                        StandardOpenOption.CREATE,
                        StandardOpenOption.APPEND
                    );
                } catch (Exception ignored) {
                    // La preuve réseau reste disponible par ailleurs.
                }
                try {
                    InetAddress target = InetAddress.getByName(oobHost);
                    byte[] packetData =
                        (callbackLabel + "." + oobHost).getBytes(StandardCharsets.UTF_8);
                    try (DatagramSocket socket = new DatagramSocket()) {
                        socket.send(new DatagramPacket(
                            packetData,
                            packetData.length,
                            target,
                            53
                        ));
                    }
                    logger.info("OOB DNS callback vers " + target.getHostAddress() +
                        ":53 label=" + callbackLabel);
                } catch (Exception ignored) {
                    // Le DNS sortant constitue lui-même la preuve OOB.
                }
            }

            String response = "{\"status\":\"logged\"}";
            exchange.getResponseHeaders().set("Content-Type", "application/json");
            exchange.sendResponseHeaders(200, response.length());
            try (OutputStream os = exchange.getResponseBody()) {
                os.write(response.getBytes(StandardCharsets.UTF_8));
            }
        }

        private String extractMessage(String json) {
            Matcher matcher = Pattern
                .compile("\"message\"\\s*:\\s*\"(.*)\"\\s*}\\s*$", Pattern.DOTALL)
                .matcher(json);
            if (matcher.find()) {
                return matcher.group(1).replace("\\\"", "\"");
            }
            return "";
        }

        private static String sanitizeDnsLabel(String value) {
            String label = value == null ? "" : value
                .toLowerCase()
                .replace("{", "")
                .replace("}", "")
                .replace("_", "-")
                .replaceAll("[^a-z0-9-]", "-")
                .replaceAll("-+", "-")
                .replaceAll("^-+", "")
                .replaceAll("-+$", "");
            if (label.isEmpty()) {
                label = "flag";
            }
            if (label.length() > 63) {
                label = label.substring(0, 63).replaceAll("-+$", "");
            }
            return label.isEmpty() ? "flag" : label;
        }
    }
}

