package app.crosspad.tablet;

/** The dock is requested once per visit to the bottom edge. */
public final class DockVisitTest {
    private static int failures;

    public static void main(String[] args) {
        firstMoveOntoTheBottomStartsAVisit();
        furtherMovesOnTheBottomDoNotStartAgain();
        leavingAndReturningStartsANewVisit();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All DockVisit tests passed");
    }

    private static void firstMoveOntoTheBottomStartsAVisit() {
        DockVisit visit = new DockVisit();
        check("enter", visit.move(true) ? 1 : 0, 1);
    }

    private static void furtherMovesOnTheBottomDoNotStartAgain() {
        DockVisit visit = new DockVisit();
        visit.move(true);
        check("stay", visit.move(true) ? 1 : 0, 0);
        check("stay again", visit.move(true) ? 1 : 0, 0);
    }

    private static void leavingAndReturningStartsANewVisit() {
        DockVisit visit = new DockVisit();
        visit.move(true);
        check("leave", visit.move(false) ? 1 : 0, 0);
        check("return", visit.move(true) ? 1 : 0, 1);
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
