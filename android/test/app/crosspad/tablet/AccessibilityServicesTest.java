package app.crosspad.tablet;

/** Plain-Java tests for the enabled-accessibility-services list. */
public final class AccessibilityServicesTest {
    private static final String OURS_LONG = "app.crosspad.tablet/app.crosspad.tablet.EdgeService";
    private static final String OURS_SHORT = "app.crosspad.tablet/.EdgeService";
    private static final String OTHER = "com.other/.Reader";
    private static final String OTHER_LONG = "com.other/com.other.Reader";

    private static int failures;

    public static void main(String[] args) {
        nullAndEmptyListsStayEmptyWithoutOurs();
        keepsOtherServicesExactly();
        removesOursInShortOrLongForm();
        removesDuplicateOursEntries();
        addsOursWithoutDroppingOthers();
        addingOursDoesNotDuplicateIt();
        if (failures > 0) {
            System.out.println(failures + " FAILED");
            System.exit(1);
        }
        System.out.println("All AccessibilityServices tests passed");
    }

    private static void nullAndEmptyListsStayEmptyWithoutOurs() {
        checkEquals("null without ours", AccessibilityServices.withoutOurs(null), "");
        checkEquals("empty without ours", AccessibilityServices.withoutOurs(""), "");
        check("null does not contain ours", AccessibilityServices.containsOurs(null), false);
        check("empty does not contain ours", AccessibilityServices.containsOurs(""), false);
    }

    private static void keepsOtherServicesExactly() {
        String list = OTHER + ":" + OTHER_LONG;
        checkEquals("others kept", AccessibilityServices.withoutOurs(list), list);
        check("others are not ours", AccessibilityServices.containsOurs(list), false);
    }

    private static void removesOursInShortOrLongForm() {
        checkEquals("long form removed",
                AccessibilityServices.withoutOurs(OTHER + ":" + OURS_LONG), OTHER);
        checkEquals("short form removed",
                AccessibilityServices.withoutOurs(OURS_SHORT + ":" + OTHER), OTHER);
        check("long form detected", AccessibilityServices.containsOurs(OURS_LONG), true);
        check("short form detected", AccessibilityServices.containsOurs(OTHER + ":" + OURS_SHORT), true);
    }

    private static void removesDuplicateOursEntries() {
        String list = OURS_LONG + ":" + OTHER + ":" + OURS_SHORT + ":" + OURS_LONG;
        checkEquals("duplicates of ours removed", AccessibilityServices.withoutOurs(list), OTHER);
    }

    private static void addsOursWithoutDroppingOthers() {
        checkEquals("add to null", AccessibilityServices.withOurs(null, OURS_LONG), OURS_LONG);
        checkEquals("add to empty", AccessibilityServices.withOurs("", OURS_LONG), OURS_LONG);
        checkEquals("add beside others",
                AccessibilityServices.withOurs(OTHER + ":" + OTHER_LONG, OURS_LONG),
                OTHER + ":" + OTHER_LONG + ":" + OURS_LONG);
    }

    /** A crashed service is rebound by removing it and adding it again, so withOurs starts from a clean list. */
    private static void addingOursDoesNotDuplicateIt() {
        String cleaned = AccessibilityServices.withoutOurs(OTHER + ":" + OURS_SHORT);
        checkEquals("re-add after remove",
                AccessibilityServices.withOurs(cleaned, OURS_LONG), OTHER + ":" + OURS_LONG);
        checkEquals("already present stays once",
                AccessibilityServices.withOurs(OTHER + ":" + OURS_LONG, OURS_LONG),
                OTHER + ":" + OURS_LONG);
    }

    private static void checkEquals(String name, String actual, String expected) {
        if (actual == null ? expected != null : !actual.equals(expected)) {
            fail(name + ": expected " + expected + " but was " + actual);
        }
    }

    private static void check(String name, boolean actual, boolean expected) {
        if (actual != expected) {
            fail(name + ": expected " + expected + " but was " + actual);
        }
    }

    private static void fail(String message) {
        failures++;
        System.out.println("FAIL " + message);
    }
}
