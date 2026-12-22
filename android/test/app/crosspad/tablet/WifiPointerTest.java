package app.crosspad.tablet;

import java.util.List;

/** Plain-Java tests for the software pointer and its 1 px return strip. */
public final class WifiPointerTest {
    private static int failures;

    public static void main(String[] args) {
        parkingOnTheLeftReportsEnterThenExit();
        parkingOnTheRightReportsEnterThenExit();
        movingAlongTheStripReportsMove();
        rotationKeepsThePointerOnScreen();
        densityScalesHidDeltas();
        bottomEdgeIsReported();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All WifiPointer tests passed");
    }

    /** State transition: park slam enters the strip, the +6 step leaves it. */
    private static void parkingOnTheLeftReportsEnterThenExit() {
        WifiPointer pointer = new WifiPointer(2560, 1600, 1f, false);
        List<WifiPointer.Edge> slam = pointer.move(-4000, 0);
        List<WifiPointer.Edge> step = pointer.move(6, 0);
        check("park events", slam.size() + step.size(), 2);
        check("enter", slam.get(0).type, EdgeEvents.ENTER);
        check("exit", step.get(0).type, EdgeEvents.EXIT);
        check("left strip after park", pointer.onReturnStrip() ? 1 : 0, 0);
        check("x after +6", pointer.x(), 6);
    }

    private static void parkingOnTheRightReportsEnterThenExit() {
        WifiPointer pointer = new WifiPointer(2560, 1600, 1f, true);
        List<WifiPointer.Edge> slam = pointer.move(4000, 0);
        List<WifiPointer.Edge> step = pointer.move(-6, 0);
        check("right park events", slam.size() + step.size(), 2);
        check("right enter", slam.get(0).type, EdgeEvents.ENTER);
        check("right exit", step.get(0).type, EdgeEvents.EXIT);
        check("x after -6", pointer.x(), 2560 - 1 - 6);
    }

    private static void movingAlongTheStripReportsMove() {
        WifiPointer pointer = new WifiPointer(100, 100, 1f, false);
        pointer.move(-4000, 0);
        List<WifiPointer.Edge> events = pointer.move(0, 10);
        check("move on strip", events.size(), 1);
        check("move type", events.get(0).type, EdgeEvents.MOVE);
    }

    private static void rotationKeepsThePointerOnScreen() {
        WifiPointer pointer = new WifiPointer(200, 100, 1f, false);
        pointer.move(1000, 1000);
        pointer.setDisplay(80, 60, 1f, true);
        if (pointer.x() > 79 || pointer.y() > 59) {
            fail("pointer left the rotated display");
        }
    }

    private static void densityScalesHidDeltas() {
        WifiPointer pointer = new WifiPointer(1000, 1000, 2f, false);
        int before = pointer.x();
        pointer.move(3, 0);
        check("density factor", pointer.x() - before, 6);
    }

    private static void bottomEdgeIsReported() {
        WifiPointer pointer = new WifiPointer(100, 50, 1f, false);
        pointer.move(0, 4000);
        check("at bottom", pointer.atBottom() ? 1 : 0, 1);
        check("y at last pixel", pointer.y(), 49);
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
