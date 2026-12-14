package io.github.kouzakiumi.pcldesk;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Map;

/** The only fields from the Flutter event that can reach Android notifications.
 * Kept independent of Android so the input and privacy rules can run offline. */
final class TaskNotice {
    static final String CHANNEL = "pocket_tasks";
    static final int ID = 1043; // Host's ongoing service uses 42 and a different channel.
    private static final String PREFIX = "task-";
    final String tag;
    final String text;

    private TaskNotice(String tag, String text) {
        this.tag = tag;
        this.text = text;
    }

    static TaskNotice forBackground(Object arguments, boolean background, String preference) {
        if (!background || !"true".equals(preference)) return null;
        if (!(arguments instanceof Map<?, ?> map) || map.size() != 2 ||
                !(map.get("kind") instanceof String kind) ||
                !(map.get("key") instanceof String key) ||
                key.length() > 512 || key.trim().isEmpty() ||
                key.chars().anyMatch(Character::isISOControl)) return null;
        String text = switch (kind) {
            case "approval" -> "有操作等待审批，点按返回应用。";
            case "question" -> "有问题等待回答，点按返回应用。";
            case "done" -> "本次任务已完成，点按返回应用。";
            case "error" -> "本次任务遇到问题，点按返回应用。";
            default -> null;
        };
        if (text == null) return null;
        // Reuse a tag for updates to this task. Never put the raw session ID in
        // the system notification, launch intent, preferences, or logs.
        try {
            byte[] bytes = MessageDigest.getInstance("SHA-256").digest(key.getBytes(StandardCharsets.UTF_8));
            StringBuilder tag = new StringBuilder(PREFIX);
            for (int i = 0; i < 16; i++) {
                tag.append(Character.forDigit((bytes[i] & 0xff) >>> 4, 16));
                tag.append(Character.forDigit(bytes[i] & 15, 16));
            }
            return new TaskNotice(tag.toString(), text);
        } catch (NoSuchAlgorithmException impossible) {
            return null;
        }
    }

    static boolean owns(int id, String tag, String channel) {
        return id == ID && tag != null && tag.startsWith(PREFIX) && CHANNEL.equals(channel);
    }
}
