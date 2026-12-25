package app.crosspad.tablet;

/**
 * Session and visit numbers carried to the main thread. A callback from an older session,
 * or a mouse report from a previous visit, is ignored.
 */
final class SessionGate {
    private int session;
    private int visit = 1;
    /** The session whose cursor, finger or keys may be down on the tablet; it can already be lost. */
    private int inputOwner;

    synchronized void begin(int session) {
        this.session = session;
    }

    synchronized void end(int session) {
        if (this.session == session) {
            this.session = 0;
        }
    }

    synchronized boolean isLinked() {
        return session != 0;
    }

    synchronized void left() {
        visit++;
    }

    synchronized boolean accepts(int session) {
        return session != 0 && session == this.session;
    }

    synchronized boolean acceptsMouse(int session, int visit) {
        return accepts(session) && visit == this.visit;
    }

    synchronized int visit() {
        return visit;
    }

    /** @return true when another session still held the input, which must be released first */
    synchronized boolean takeInput(int session) {
        boolean releaseFirst = inputOwner != 0 && inputOwner != session;
        inputOwner = session;
        return releaseFirst;
    }

    /** @return true when the lost session held the input, which must be released now */
    synchronized boolean loseInput(int session) {
        if (session == 0 || inputOwner != session) {
            return false;
        }
        inputOwner = 0;
        return true;
    }
}
