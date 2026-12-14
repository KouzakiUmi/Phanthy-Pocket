package io.github.kouzakiumi.pcldesk;

import java.util.HashSet;
import java.util.Map;
import java.util.Set;

/** Plain JDK fixture. No Android runtime, network, session or device needed. */
public final class TaskNoticesTest {
    private static void check(boolean value) {
        if (!value) throw new AssertionError();
    }

    private static TaskNotice create(String kind, String key) {
        return TaskNotice.forBackground(Map.of("kind", kind, "key", key), true, "true");
    }

    public static void main(String[] args) {
        String key = "demo-session-private-123";
        Object payload = Map.of("kind", "approval", "key", key);
        check(TaskNotice.forBackground(payload, false, "true") == null);
        check(TaskNotice.forBackground(payload, true, "false") == null);
        check(TaskNotice.forBackground(payload, true, null) == null);
        check(TaskNotice.forBackground(payload, true, "yes") == null);
        check(TaskNotice.forBackground(null, true, "true") == null);
        check(TaskNotice.forBackground(Map.of("kind", "question"), true, "true") == null);
        check(TaskNotice.forBackground(Map.of("kind", "done", "key", 5), true, "true") == null);
        check(TaskNotice.forBackground(Map.of("kind", "error", "key", key, "body", "secret"), true, "true") == null);
        check(create("unknown", key) == null);
        check(create("approval", "  ") == null);
        check(create("approval", "line\nbreak") == null);
        check(create("done", "a".repeat(513)) == null);
        check(create("done", "a".repeat(512)) != null);

        Set<String> texts = new HashSet<>();
        String tag = create("done", key).tag;
        for (String kind : new String[]{"approval", "question", "done", "error"}) {
            TaskNotice current = create(kind, key);
            TaskNotice other = create(kind, "another-test-session");
            check(tag.equals(current.tag));
            check(!other.tag.equals(tag));
            check(!current.text.contains(key) && !current.tag.contains(key));
            check(current.text.equals(other.text) && texts.add(current.text));
        }
        // Java String.hashCode() collides for Aa and BB, notification tags must not.
        check(!create("question", "Aa").tag.equals(create("question", "BB").tag));
        check(TaskNotice.owns(TaskNotice.ID, tag, TaskNotice.CHANNEL));
        check(!TaskNotice.owns(42, null, "pcl_local"));
        check(!TaskNotice.owns(42, tag, TaskNotice.CHANNEL));
        check(!TaskNotice.owns(TaskNotice.ID, null, TaskNotice.CHANNEL));
        check(!TaskNotice.owns(TaskNotice.ID, tag, "pcl_local"));
        check(!TaskNotice.owns(TaskNotice.ID, "other", TaskNotice.CHANNEL));
        System.out.println("PASS background opt-in, 4 fixed notices, input validation, per-task tags, service isolation");
    }
}
