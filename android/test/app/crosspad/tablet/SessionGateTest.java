package app.crosspad.tablet;

/** Stale session and visit events must not reach the main thread. */
public final class SessionGateTest {
    private static int failures;

    public static void main(String[] args) {
        olderSessionIsIgnored();
        previousVisitMouseIsIgnoredAfterReturn();
        currentVisitMouseIsAccepted();
        aReplacedSessionIsCleanedUpOnce();
        aLateLossDoesNotTouchTheNewOwner();
        aReplacedSessionLeavesTheMacLinked();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All SessionGate tests passed");
    }

    private static void olderSessionIsIgnored() {
        SessionGate gate = new SessionGate();
        gate.begin(1);
        check("current session", gate.accepts(1) ? 1 : 0, 1);
        gate.end(1);
        gate.begin(2);
        check("older session", gate.accepts(1) ? 1 : 0, 0);
        check("new session", gate.accepts(2) ? 1 : 0, 1);
    }

    /** Leaving and coming back starts a new visit; a report tagged with the old visit is stale. */
    private static void previousVisitMouseIsIgnoredAfterReturn() {
        SessionGate gate = new SessionGate();
        gate.begin(1);
        int firstVisit = gate.visit();
        gate.left();
        gate.begin(1);
        check("old visit dropped", gate.acceptsMouse(1, firstVisit) ? 1 : 0, 0);
        check("new visit kept", gate.acceptsMouse(1, gate.visit()) ? 1 : 0, 1);
    }

    private static void currentVisitMouseIsAccepted() {
        SessionGate gate = new SessionGate();
        gate.begin(3);
        check("same visit", gate.acceptsMouse(3, gate.visit()) ? 1 : 0, 1);
    }

    /** The new Mac link can be live before the old one's loss is handled; its input must still be released. */
    private static void aReplacedSessionIsCleanedUpOnce() {
        SessionGate gate = new SessionGate();
        gate.begin(1);
        check("nothing to release at first", gate.takeInput(1) ? 1 : 0, 0);
        gate.end(1);
        gate.begin(2);
        check("old input is released on its loss", gate.loseInput(1) ? 1 : 0, 1);
        check("and only once", gate.loseInput(1) ? 1 : 0, 0);
        check("nothing left for the new session", gate.takeInput(2) ? 1 : 0, 0);
    }

    private static void aLateLossDoesNotTouchTheNewOwner() {
        SessionGate gate = new SessionGate();
        gate.takeInput(1);
        check("taking over releases the old input", gate.takeInput(2) ? 1 : 0, 1);
        check("the late loss is ignored", gate.loseInput(1) ? 1 : 0, 0);
        check("the new owner is still released on its own loss", gate.loseInput(2) ? 1 : 0, 1);
    }

    /** The Wi-Fi low latency mode follows this: it must survive a reconnect and end with the last link. */
    private static void aReplacedSessionLeavesTheMacLinked() {
        SessionGate gate = new SessionGate();
        check("not linked at first", gate.isLinked() ? 1 : 0, 0);
        gate.begin(1);
        gate.begin(2);
        gate.end(1);
        check("still linked after the old one's loss", gate.isLinked() ? 1 : 0, 1);
        gate.end(2);
        check("not linked after the last loss", gate.isLinked() ? 1 : 0, 0);
    }

    private static void check(String name, long actual, long expected) {
        if (actual != expected) {
            fail(name + ": expected " + expected + " but was " + actual);
        }
    }

    private static void fail(String message) {
        failures++;
        System.out.println("FAIL " + message);
    }
}
