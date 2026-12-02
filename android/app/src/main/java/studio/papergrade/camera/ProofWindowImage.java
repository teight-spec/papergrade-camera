package studio.papergrade.camera;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.drawable.Drawable;
import android.widget.ImageView;
import androidx.core.view.ViewCompat;

/** Decoration of the exact FIT_CENTER image already on screen, not a touch layer. */
final class ProofWindowImage extends ImageView {
    private final Paint outline=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF scene=new RectF(),selection=new RectF();
    private final float dp;
    private StripWindow box;
    private int uprightW,uprightH;
    ProofWindowImage(Context context){
        super(context);dp=getResources().getDisplayMetrics().density;
        setScaleType(ScaleType.FIT_CENTER);
        setContentDescription("黑白印放预览");
        outline.setStyle(Paint.Style.STROKE);
    }
    void showWindow(StripWindow window,int width,int height,int region){
        box=window;uprightW=width;uprightH=height;
        ViewCompat.setStateDescription(this,box==null?null:"试条位置："+StripWindow.LABELS[region]+"；整幅印相不裁切");
        invalidate();
    }
    @Override protected void onDraw(Canvas canvas){
        super.onDraw(canvas);
        Drawable drawable=getDrawable();
        if(box==null || drawable==null || uprightW<=0 || uprightH<=0)return;
        Rect edges=drawable.getBounds();
        if(edges.isEmpty())return;
        scene.set(edges);
        selection.set(edges.left+(float)((double)box.x*edges.width()/uprightW),
                edges.top+(float)((double)box.y*edges.height()/uprightH),
                edges.left+(float)((double)(box.x+box.w)*edges.width()/uprightW),
                edges.top+(float)((double)(box.y+box.h)*edges.height()/uprightH));
        getImageMatrix().mapRect(scene);getImageMatrix().mapRect(selection);
        scene.offset(getPaddingLeft(),getPaddingTop());selection.offset(getPaddingLeft(),getPaddingTop());
        int saved=canvas.save();
        canvas.clipRect(scene);
        outline.setColor(StudioUi.PROOF_DARK);outline.setStrokeWidth(3.5f*dp);canvas.drawRect(selection,outline);
        outline.setColor(StudioUi.PROOF_LIGHT);outline.setStrokeWidth(1.2f*dp);canvas.drawRect(selection,outline);
        canvas.restoreToCount(saved);
    }
}
