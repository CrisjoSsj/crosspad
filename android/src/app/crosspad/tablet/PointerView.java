package app.crosspad.tablet;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.view.View;

/**
 * Ordinary arrow drawn on a full-screen overlay. Moving it only invalidates; the window
 * itself stays put so the system does not relayout on every HID report.
 */
final class PointerView extends View {
    private static final float ARROW_DP = 20f;
    private static final float STROKE_DP = 1.5f;

    private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint stroke = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path arrow = new Path();
    private float x;
    private float y;

    PointerView(Context context) {
        super(context);
        float density = context.getResources().getDisplayMetrics().density;
        float arrowHeight = ARROW_DP * density;
        fill.setStyle(Paint.Style.FILL);
        fill.setColor(0xFF202124);
        stroke.setStyle(Paint.Style.STROKE);
        stroke.setStrokeWidth(STROKE_DP * density);
        stroke.setColor(0xFFFFFFFF);
        setWillNotDraw(false);
        arrow.moveTo(0, 0);
        arrow.lineTo(0, arrowHeight);
        arrow.lineTo(arrowHeight * 0.35f, arrowHeight * 0.72f);
        arrow.lineTo(arrowHeight * 0.55f, arrowHeight * 1.15f);
        arrow.lineTo(arrowHeight * 0.78f, arrowHeight * 1.05f);
        arrow.lineTo(arrowHeight * 0.52f, arrowHeight * 0.62f);
        arrow.lineTo(arrowHeight * 0.95f, arrowHeight * 0.62f);
        arrow.close();
    }

    void moveTo(float x, float y) {
        this.x = x;
        this.y = y;
        invalidate();
    }

    @Override
    protected void onDraw(Canvas canvas) {
        canvas.save();
        canvas.translate(x, y);
        canvas.drawPath(arrow, stroke);
        canvas.drawPath(arrow, fill);
        canvas.restore();
    }
}
