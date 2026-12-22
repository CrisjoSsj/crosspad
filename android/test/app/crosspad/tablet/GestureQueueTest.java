package app.crosspad.tablet;

import java.util.ArrayList;
import java.util.List;

/** Plain-Java tests for stroke order: one gesture in flight, the rest wait. */
public final class GestureQueueTest {
    private static int failures;

    public static void main(String[] args) {
        doubleClickWaitsForEachStroke();
        tripleClickKeepsEveryClick();
        clickStraightAfterADragRunsInOrder();
        releaseWhileASegmentIsInFlightLosesNothing();
        rightClickThenLeftClickWaits();
        cancelInTheMiddleDropsTheQueue();
        refuseResetsTheQueue();
        releaseDropsWhatHasNotStartedAndLiftsWhatIsDown();
        stationaryStrokeKeepsTheSameEndPoint();
        flingEndIsTheStartOfTheNextStroke();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All GestureQueue tests passed");
    }

    /** State transition: a second click is not dispatched until the first stroke completes. */
    private static void doubleClickWaitsForEachStroke() {
        Fake dispatcher = new Fake();
        GestureQueue queue = new GestureQueue(dispatcher, 500);
        queue.submit(click());
        check("double click starts with one stroke", dispatcher.accepted.size(), 1);
        check("first stroke is the down", kind(dispatcher, 0), GestureQueue.Kind.DOWN);
        queue.completed();
        check("lift waits for the down", dispatcher.accepted.size(), 2);
        check("second stroke is the lift", kind(dispatcher, 1), GestureQueue.Kind.LIFT);
        queue.completed();
        check("second click waits for the first lift", dispatcher.accepted.size(), 2);
        queue.submit(click());
        check("second down after the first click", dispatcher.accepted.size(), 3);
        check("second down", kind(dispatcher, 2), GestureQueue.Kind.DOWN);
        queue.completed();
        queue.completed();
        check("both clicks finished", dispatcher.accepted.size(), 4);
        check("second lift", kind(dispatcher, 3), GestureQueue.Kind.LIFT);
    }

    private static void tripleClickKeepsEveryClick() {
        Fake dispatcher = new Fake();
        GestureQueue queue = new GestureQueue(dispatcher, 500);
        for (int i = 0; i < 3; i++) {
            queue.submit(click());
        }
        check("triple click starts with one stroke", dispatcher.accepted.size(), 1);
        for (int i = 0; i < 5; i++) {
            queue.completed();
        }
        check("three clicks are six strokes", dispatcher.accepted.size(), 6);
        check("last stroke is a lift", kind(dispatcher, 5), GestureQueue.Kind.LIFT);
        int downs = 0;
        int lifts = 0;
        for (GestureQueue.Stroke stroke : dispatcher.accepted) {
            if (stroke.kind == GestureQueue.Kind.DOWN) {
                downs++;
            }
            if (stroke.kind == GestureQueue.Kind.LIFT) {
                lifts++;
            }
        }
        check("three downs", downs, 3);
        check("three lifts", lifts, 3);
    }

    private static void clickStraightAfterADragRunsInOrder() {
        Fake dispatcher = new Fake();
        GestureQueue queue = new GestureQueue(dispatcher, 500);
        queue.submit(List.of(
                GestureMachine.Action.at(GestureMachine.Kind.DOWN, 10, 10),
                GestureMachine.Action.at(GestureMachine.Kind.MOVE, 40, 10),
                GestureMachine.Action.at(GestureMachine.Kind.UP, 40, 10)));
        queue.submit(clickAt(40, 10));
        check("drag starts with the down", kind(dispatcher, 0), GestureQueue.Kind.DOWN);
        queue.completed();
        check("move follows the down", kind(dispatcher, 1), GestureQueue.Kind.MOVE);
        queue.completed();
        check("drag lift follows the move", kind(dispatcher, 2), GestureQueue.Kind.LIFT);
        queue.completed();
        check("click after the drag", kind(dispatcher, 3), GestureQueue.Kind.DOWN);
        queue.completed();
        check("click lift", kind(dispatcher, 4), GestureQueue.Kind.LIFT);
        check("drag then click is five strokes", dispatcher.accepted.size(), 5);
    }

    /** The lift stays queued while the down is in flight, then runs. The finger is lifted. */
    private static void releaseWhileASegmentIsInFlightLosesNothing() {
        Fake dispatcher = new Fake();
        GestureQueue queue = new GestureQueue(dispatcher, 500);
        queue.submit(List.of(
                GestureMachine.Action.at(GestureMachine.Kind.DOWN, 8, 9),
                GestureMachine.Action.at(GestureMachine.Kind.MOVE, 18, 9),
                GestureMachine.Action.at(GestureMachine.Kind.UP, 18, 9)));
        check("only the down is in flight", dispatcher.accepted.size(), 1);
        queue.completed();
        check("move was not lost", kind(dispatcher, 1), GestureQueue.Kind.MOVE);
        check("move x", (long) dispatcher.accepted.get(1).toX, 18);
        queue.completed();
        check("lift was not lost", kind(dispatcher, 2), GestureQueue.Kind.LIFT);
        queue.completed();
        check("finger lifted", queue.fingerDown() ? 1 : 0, 0);
        check("three strokes ran", dispatcher.accepted.size(), 3);
    }

    private static void rightClickThenLeftClickWaits() {
        Fake dispatcher = new Fake();
        GestureQueue queue = new GestureQueue(dispatcher, 500);
        queue.submit(List.of(GestureMachine.Action.at(GestureMachine.Kind.LONG_PRESS, 12, 14)));
        queue.submit(clickAt(12, 14));
        check("long press starts alone", dispatcher.accepted.size(), 1);
        check("long press", kind(dispatcher, 0), GestureQueue.Kind.LONG_PRESS);
        queue.completed();
        check("left click waits for the long press", kind(dispatcher, 1), GestureQueue.Kind.DOWN);
        queue.completed();
        check("left click lift", kind(dispatcher, 2), GestureQueue.Kind.LIFT);
    }

    private static void cancelInTheMiddleDropsTheQueue() {
        Fake dispatcher = new Fake();
        GestureQueue queue = new GestureQueue(dispatcher, 500);
        queue.submit(List.of(
                GestureMachine.Action.at(GestureMachine.Kind.DOWN, 4, 4),
                GestureMachine.Action.at(GestureMachine.Kind.MOVE, 20, 4),
                GestureMachine.Action.at(GestureMachine.Kind.UP, 20, 4)));
        queue.cancelled();
        queue.completed();
        check("cancel drops the rest", dispatcher.accepted.size(), 1);
        check("cancel lifts the finger state", queue.fingerDown() ? 1 : 0, 0);
        queue.submit(clickAt(4, 4));
        check("a later click still runs", dispatcher.accepted.size(), 2);
        check("later click down", kind(dispatcher, 1), GestureQueue.Kind.DOWN);
    }

    private static void refuseResetsTheQueue() {
        Fake dispatcher = new Fake();
        dispatcher.refuseNext = true;
        GestureQueue queue = new GestureQueue(dispatcher, 500);
        queue.submit(click());
        check("refused stroke is not kept", dispatcher.accepted.size(), 0);
        check("refuse clears the finger", queue.fingerDown() ? 1 : 0, 0);
        queue.submit(click());
        check("queue works after a refuse", dispatcher.accepted.size(), 1);
    }

    /** release() drops strokes that have not started and lifts a finger that is down. */
    private static void releaseDropsWhatHasNotStartedAndLiftsWhatIsDown() {
        Fake dispatcher = new Fake();
        GestureQueue queue = new GestureQueue(dispatcher, 500);
        queue.submit(List.of(
                GestureMachine.Action.at(GestureMachine.Kind.DOWN, 6, 6),
                GestureMachine.Action.at(GestureMachine.Kind.MOVE, 30, 6)));
        queue.submit(clickAt(30, 6));
        check("down is in flight", dispatcher.accepted.size(), 1);
        queue.release();
        queue.completed();
        check("queued move and click were dropped", dispatcher.accepted.size(), 2);
        check("release lifts the finger", kind(dispatcher, 1), GestureQueue.Kind.LIFT);
        queue.completed();
        check("nothing else starts", dispatcher.accepted.size(), 2);
        check("finger is up", queue.fingerDown() ? 1 : 0, 0);
    }

    /** A stroke that does not move ends where it started, with no extra offset. */
    private static void stationaryStrokeKeepsTheSameEndPoint() {
        Fake dispatcher = new Fake();
        GestureQueue queue = new GestureQueue(dispatcher, 500);
        queue.submit(clickAt(15, 25));
        GestureQueue.Stroke down = dispatcher.accepted.get(0);
        check("down from x", (long) down.fromX, 15);
        check("down to x", (long) down.toX, 15);
        check("down from y", (long) down.fromY, 25);
        check("down to y", (long) down.toY, 25);
        queue.completed();
        GestureQueue.Stroke lift = dispatcher.accepted.get(1);
        check("lift starts where down ended", (long) lift.fromX, (long) down.toX);
        check("lift ends where it started", (long) lift.toX, 15);
    }

    /** The clamped fling end is the remembered point, so the next stroke starts there. */
    private static void flingEndIsTheStartOfTheNextStroke() {
        Fake dispatcher = new Fake();
        GestureQueue queue = new GestureQueue(dispatcher, 500);
        queue.submit(List.of(
                GestureMachine.Action.at(GestureMachine.Kind.DOWN, 40, 40),
                new GestureMachine.Action(GestureMachine.Kind.UP, 40, 40, 200f, -400f, true)));
        queue.completed();
        GestureQueue.Stroke lift = dispatcher.accepted.get(1);
        check("fling x", (long) lift.toX, 50);
        check("fling y clamped", (long) lift.toY, 20);
        queue.completed();
        check("remembered fling end x", (long) queue.lastX(), 50);
        check("remembered fling end y", (long) queue.lastY(), 20);
    }

    private static List<GestureMachine.Action> click() {
        return clickAt(10, 10);
    }

    private static List<GestureMachine.Action> clickAt(float x, float y) {
        return List.of(
                GestureMachine.Action.at(GestureMachine.Kind.DOWN, x, y),
                GestureMachine.Action.at(GestureMachine.Kind.UP, x, y));
    }

    private static GestureQueue.Kind kind(Fake dispatcher, int index) {
        return dispatcher.accepted.get(index).kind;
    }

    private static void check(String name, long actual, long expected) {
        if (actual != expected) {
            fail(name + ": expected " + expected + " but was " + actual);
        }
    }

    private static void check(String name, GestureQueue.Kind actual, GestureQueue.Kind expected) {
        if (actual != expected) {
            fail(name + ": expected " + expected + " but was " + actual);
        }
    }

    private static void fail(String message) {
        failures++;
        System.out.println("FAIL " + message);
    }

    private static final class Fake implements GestureQueue.Dispatcher {
        final List<GestureQueue.Stroke> accepted = new ArrayList<>();
        boolean refuseNext;

        @Override
        public boolean accept(GestureQueue.Stroke stroke) {
            if (refuseNext) {
                refuseNext = false;
                return false;
            }
            accepted.add(stroke);
            return true;
        }
    }
}
