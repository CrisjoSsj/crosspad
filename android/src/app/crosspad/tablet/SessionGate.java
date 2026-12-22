package app.crosspad.tablet;

/**
 * Session and visit numbers carried to the main thread. A callback from an older session,
 * or a mouse report from a previous visit, is ignored.
 */
final class SessionGate {
    private int session;
    private int visit = 1;

    synchronized void begin(int session) {
        this.session = session;
    }

    synchronized void end(int session) {
        if (this.session == session) {
            this.session = 0;
        }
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

    synchronized boolean idle() {
        return session == 0;
    }
}
