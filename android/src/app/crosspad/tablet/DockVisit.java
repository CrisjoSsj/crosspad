package app.crosspad.tablet;

/** One dock request per visit to the bottom edge, matching {@code DockStripView}. */
final class DockVisit {
    private boolean atBottom;

    /** @return true only on the move that enters the bottom edge */
    boolean move(boolean nowAtBottom) {
        if (!nowAtBottom) {
            atBottom = false;
            return false;
        }
        if (atBottom) {
            return false;
        }
        atBottom = true;
        return true;
    }
}
