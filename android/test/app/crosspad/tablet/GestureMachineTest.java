package app.crosspad.tablet;

import java.util.List;

/** Plain-Java tests for mouse and touchpad reports turned into strokes. */
public final class GestureMachineTest {
    private static int failures;

    public static void main(String[] args) {
        leftClickPressesAndReleases();
        dragFollowsThePointer();
        rightButtonIsALongPress();
        buttonFourGoesBack();
        wheelJoinsBurstsInTheUsbDirection();
        threeNotchesScrollThreeTimesAsFarAsOne();
        wheelEndsByItselfAfterTheLastNotch();
        clickLiftsTheWheelFingerFirst();
        wheelLiftsAndRestartsAtTheBorder();
        touchpadFingerFollowsTheCentreAndFlings();
        touchpadDoesNotFlingWhenTheFingersRested();
        touchpadLiftAndRestartAtTheEdge();
        cancelResetsToACleanState();
        releaseAllLiftsAHeldFinger();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All GestureMachine tests passed");
    }

    private static void leftClickPressesAndReleases() {
        GestureMachine machine = machine();
        List<GestureMachine.Action> down = machine.mouse(mouse(1, 0, 0, 0, 0), 40, 50, 0);
        check("down", down.get(0).kind == GestureMachine.Kind.DOWN ? 1 : 0, 1);
        List<GestureMachine.Action> up = machine.mouse(mouse(0, 0, 0, 0, 0), 40, 50, 1);
        check("up", up.get(0).kind == GestureMachine.Kind.UP ? 1 : 0, 1);
        check("finger lifted", machine.fingerDown() ? 1 : 0, 0);
    }

    private static void dragFollowsThePointer() {
        GestureMachine machine = machine();
        machine.mouse(mouse(1, 0, 0, 0, 0), 10, 10, 0);
        List<GestureMachine.Action> moved = machine.mouse(mouse(1, 5, 0, 0, 0), 20, 10, 1);
        check("drag move", moved.get(0).kind == GestureMachine.Kind.MOVE ? 1 : 0, 1);
        check("drag x", (long) moved.get(0).x, 20);
    }

    private static void rightButtonIsALongPress() {
        GestureMachine machine = machine();
        List<GestureMachine.Action> actions = machine.mouse(mouse(2, 0, 0, 0, 0), 15, 16, 0);
        check("long press", actions.get(0).kind == GestureMachine.Kind.LONG_PRESS ? 1 : 0, 1);
        check("long press x", (long) actions.get(0).x, 15);
    }

    private static void buttonFourGoesBack() {
        GestureMachine machine = machine();
        List<GestureMachine.Action> actions = machine.mouse(mouse(8, 0, 0, 0, 0), 1, 1, 0);
        check("back", actions.get(0).kind == GestureMachine.Kind.BACK ? 1 : 0, 1);
    }

    /** Positive wheel swipes down, matching USB HID scrolling on Android. */
    private static void wheelJoinsBurstsInTheUsbDirection() {
        GestureMachine machine = machine();
        List<GestureMachine.Action> first = machine.mouse(mouse(0, 0, 0, 1, 0), 30, 40, 0);
        check("wheel down", first.get(0).kind == GestureMachine.Kind.DOWN ? 1 : 0, 1);
        check("wheel swipe down", first.get(1).y > 40 ? 1 : 0, 1);
        List<GestureMachine.Action> second = machine.mouse(mouse(0, 0, 0, 1, 0), 30, 40, 1);
        check("burst stays down", second.get(0).kind == GestureMachine.Kind.MOVE ? 1 : 0, 1);
        List<GestureMachine.Action> pan = machine.mouse(mouse(0, 0, 0, 0, 1), 200, 40, 2);
        GestureMachine.Action panMove = pan.get(pan.size() - 1);
        check("pan swipe left for positive pan", panMove.x < 200 ? 1 : 0, 1);
    }

    /** Boundary: the notch count scales the swipe; signum alone would make 3 equal 1. */
    private static void threeNotchesScrollThreeTimesAsFarAsOne() {
        GestureMachine one = machine();
        List<GestureMachine.Action> single = one.mouse(mouse(0, 0, 0, 1, 0), 30, 40, 0);
        float oneDistance = single.get(1).y - 40;
        GestureMachine three = machine();
        List<GestureMachine.Action> triple = three.mouse(mouse(0, 0, 0, 3, 0), 30, 40, 0);
        float threeDistance = triple.get(1).y - 40;
        check("one notch distance", (long) oneDistance, GestureMachine.WHEEL_SWIPE_PX);
        check("three notches", (long) threeDistance, 3L * GestureMachine.WHEEL_SWIPE_PX);
    }

    private static void wheelEndsByItselfAfterTheLastNotch() {
        GestureMachine machine = machine();
        machine.mouse(mouse(0, 0, 0, 1, 0), 30, 40, 0);
        List<GestureMachine.Action> ended = machine.endScroll();
        check("idle lift", ended.get(0).kind == GestureMachine.Kind.UP ? 1 : 0, 1);
        check("finger lifted after idle", machine.fingerDown() ? 1 : 0, 0);
        List<GestureMachine.Action> again = machine.endScroll();
        check("second idle is a no-op", again.size(), 0);
    }

    private static void clickLiftsTheWheelFingerFirst() {
        GestureMachine machine = machine();
        machine.mouse(mouse(0, 0, 0, 1, 0), 30, 40, 0);
        List<GestureMachine.Action> click = machine.mouse(mouse(1, 0, 0, 0, 0), 30, 40, 1);
        check("scroll lift before click", click.get(0).kind == GestureMachine.Kind.UP ? 1 : 0, 1);
        check("click down after the lift", click.get(1).kind == GestureMachine.Kind.DOWN ? 1 : 0, 1);
        machine.mouse(mouse(0, 0, 0, 0, 0), 30, 40, 2);
        machine.mouse(mouse(0, 0, 0, 1, 0), 30, 40, 3);
        List<GestureMachine.Action> right = machine.mouse(mouse(2, 0, 0, 0, 0), 30, 40, 4);
        check("scroll lift before right click", right.get(0).kind == GestureMachine.Kind.UP ? 1 : 0, 1);
        check("long press after the lift", right.get(1).kind == GestureMachine.Kind.LONG_PRESS ? 1 : 0, 1);
    }

    private static void wheelLiftsAndRestartsAtTheBorder() {
        GestureMachine machine = machine();
        machine.setBounds(100, 100);
        machine.mouse(mouse(0, 0, 0, 1, 0), 50, 90, 0);
        List<GestureMachine.Action> actions = machine.mouse(mouse(0, 0, 0, 1, 0), 50, 90, 1);
        boolean sawUp = false;
        boolean sawDown = false;
        for (GestureMachine.Action action : actions) {
            if (action.kind == GestureMachine.Kind.UP) {
                sawUp = true;
            }
            if (action.kind == GestureMachine.Kind.DOWN) {
                sawDown = true;
            }
        }
        check("wheel lifted at the border", sawUp ? 1 : 0, 1);
        check("wheel started again", sawDown ? 1 : 0, 1);
    }

    private static void touchpadFingerFollowsTheCentreAndFlings() {
        GestureMachine machine = machine();
        byte[] start = pad(2000, 1250, 2200, 1250, 2);
        List<GestureMachine.Action> down = machine.touchpad(start, 100, 200, 0);
        check("touch down at pointer", (long) down.get(0).x, 100);
        byte[] moved = pad(2100, 1250, 2300, 1250, 2);
        List<GestureMachine.Action> move = machine.touchpad(moved, 100, 200, 10_000_000L);
        check("touch move", move.get(0).kind == GestureMachine.Kind.MOVE ? 1 : 0, 1);
        check("centre moved right", move.get(0).x > 100 ? 1 : 0, 1);
        List<GestureMachine.Action> up = machine.touchpad(pad(0, 0, 0, 0, 0), 100, 200, 20_000_000L);
        check("fling release", up.get(0).fling ? 1 : 0, 1);
        check("release speed", up.get(0).vx > 0 ? 1 : 0, 1);
    }

    /** After the fingers rest longer than the 50 ms window, the lift is not a fling. */
    private static void touchpadDoesNotFlingWhenTheFingersRested() {
        GestureMachine machine = machine();
        machine.touchpad(pad(2000, 1250, 2200, 1250, 2), 100, 200, 0);
        machine.touchpad(pad(2100, 1250, 2300, 1250, 2), 100, 200, 10_000_000L);
        machine.touchpad(pad(2100, 1250, 2300, 1250, 2), 100, 200, 70_000_000L);
        List<GestureMachine.Action> up = machine.touchpad(pad(0, 0, 0, 0, 0), 100, 200, 80_000_000L);
        check("rested lift is not a fling", up.get(0).fling ? 1 : 0, 0);
        check("rested speed x", (long) up.get(0).vx, 0);
        check("rested speed y", (long) up.get(0).vy, 0);
    }

    private static void touchpadLiftAndRestartAtTheEdge() {
        GestureMachine machine = machine();
        machine.setBounds(50, 50);
        machine.touchpad(pad(2000, 1250, 2200, 1250, 2), 48, 25, 0);
        List<GestureMachine.Action> actions = machine.touchpad(pad(3900, 1250, 3990, 1250, 2), 48, 25, 1);
        boolean sawUp = false;
        boolean sawDown = false;
        for (GestureMachine.Action action : actions) {
            if (action.kind == GestureMachine.Kind.UP) {
                sawUp = true;
            }
            if (action.kind == GestureMachine.Kind.DOWN) {
                sawDown = true;
            }
        }
        check("lifted at the edge", sawUp ? 1 : 0, 1);
        check("started again", sawDown ? 1 : 0, 1);
    }

    private static void cancelResetsToACleanState() {
        GestureMachine machine = machine();
        machine.mouse(mouse(1, 0, 0, 0, 0), 5, 5, 0);
        List<GestureMachine.Action> reset = machine.systemCancelled();
        check("reset", reset.get(0).kind == GestureMachine.Kind.RESET ? 1 : 0, 1);
        check("clean", machine.fingerDown() ? 1 : 0, 0);
    }

    private static void releaseAllLiftsAHeldFinger() {
        GestureMachine machine = machine();
        machine.mouse(mouse(1, 0, 0, 0, 0), 5, 5, 0);
        List<GestureMachine.Action> lifted = machine.releaseAll();
        check("lift", lifted.get(0).kind == GestureMachine.Kind.UP ? 1 : 0, 1);
        check("released", machine.fingerDown() ? 1 : 0, 0);
    }

    private static GestureMachine machine() {
        GestureMachine machine = new GestureMachine();
        machine.setBounds(2560, 1600);
        return machine;
    }

    private static byte[] mouse(int buttons, int dx, int dy, int wheel, int pan) {
        return new byte[] {(byte) buttons, (byte) dx, (byte) dy, (byte) wheel, (byte) pan};
    }

    private static byte[] pad(int x0, int y0, int x1, int y1, int count) {
        byte[] report = new byte[17];
        report[0] = 1;
        if (count > 0) {
            report[1] = 0x03;
            report[2] = 0;
            put(report, 3, x0);
            put(report, 5, y0);
        } else {
            report[1] = 0x01;
        }
        if (count > 1) {
            report[7] = 0x03;
            report[8] = 1;
            put(report, 9, x1);
            put(report, 11, y1);
        } else {
            report[7] = 0x01;
            report[8] = 1;
        }
        report[15] = (byte) count;
        return report;
    }

    private static void put(byte[] report, int offset, int value) {
        report[offset] = (byte) value;
        report[offset + 1] = (byte) (value >> 8);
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
