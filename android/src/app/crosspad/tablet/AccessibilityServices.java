package app.crosspad.tablet;

/**
 * Colon-separated {@code enabled_accessibility_services} list. Other services keep their
 * original spelling; ours is recognised in short ({@code pkg/.Service}) or long form.
 */
final class AccessibilityServices {
    static final String PACKAGE = "app.crosspad.tablet";
    static final String CLASS = "app.crosspad.tablet.EdgeService";
    static final String FLATTENED = PACKAGE + "/" + CLASS;

    private AccessibilityServices() {
    }

    static boolean containsOurs(String list) {
        if (list == null || list.isEmpty()) {
            return false;
        }
        for (String entry : list.split(":", -1)) {
            if (isOurs(entry)) {
                return true;
            }
        }
        return false;
    }

    static String withoutOurs(String list) {
        if (list == null || list.isEmpty()) {
            return "";
        }
        StringBuilder kept = new StringBuilder();
        for (String entry : list.split(":", -1)) {
            if (entry.isEmpty() || isOurs(entry)) {
                continue;
            }
            if (kept.length() > 0) {
                kept.append(':');
            }
            kept.append(entry);
        }
        return kept.toString();
    }

    static String withOurs(String list, String flattenedOurs) {
        if (containsOurs(list)) {
            return list;
        }
        String others = withoutOurs(list);
        if (others.isEmpty()) {
            return flattenedOurs;
        }
        return others + ":" + flattenedOurs;
    }

    private static boolean isOurs(String entry) {
        int slash = entry.indexOf('/');
        if (slash <= 0 || slash == entry.length() - 1) {
            return false;
        }
        String pkg = entry.substring(0, slash);
        String cls = entry.substring(slash + 1);
        if (!PACKAGE.equals(pkg)) {
            return false;
        }
        if (cls.charAt(0) == '.') {
            cls = pkg + cls;
        }
        return CLASS.equals(cls);
    }
}
