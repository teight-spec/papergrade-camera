package studio.papergrade.camera;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.*;
import android.os.SystemClock;
import android.view.MotionEvent;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import androidx.camera.core.ImageProxy;
import java.nio.ByteBuffer;

/** A software-backed mono-only finder. The thread paints the locked surface, not a shared Bitmap
 * on a UI ImageView. A frame is never displayed in color, even before the first analysis result. */
final class FinderSurface extends SurfaceView implements SurfaceHolder.Callback {
    interface Focus { void at(float sourceX,float sourceY,int sourceW,int sourceH); }
    private volatile Focus focus;
    private volatile long active;
    private volatile FinderLease.Look expected;
    private volatile boolean available;
    private volatile Mapping drawn;
    private volatile long markTime,markDuration=750L;
    private volatile float markX,markY;
    private float touchX=Float.NaN,touchY=Float.NaN;
    private final float density;
    // Accessed only by the serial analysis executor.
    private final Paint imagePaint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
    private final Paint markPaint=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint focusPaint=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Rect cropRect=new Rect();
    private final RectF dstRect=new RectF();
    private byte[] bytes=new byte[0];
    private int[] pixels=new int[0];
    private Bitmap bitmap;
    static final class Mapping {
        final float left,top,right,bottom;
        final int cropLeft,cropTop,width,height;
        final Upright upright;
        Mapping(RectF shown,Rect crop,Upright upright,int width,int height) {
            left=shown.left;top=shown.top;right=shown.right;bottom=shown.bottom;
            cropLeft=crop.left;cropTop=crop.top;
            this.upright=upright;this.width=width;this.height=height;
        }
        boolean contains(float x,float y){return x>=left && x<right && y>=top && y<bottom;}
        float centerX(){return (left+right)*.5f;}
        float centerY(){return (top+bottom)*.5f;}
        float shownWidth(){return right-left;}
        float shownHeight(){return bottom-top;}
    }
    FinderSurface(Context c) {
        super(c);
        density=c.getResources().getDisplayMetrics().density;
        // SurfaceView defaults to RGB_565. Its unequal per-channel precision can tint neutral
        // ARGB pixels after quantization (before display/PixelCopy); use equal 8-bit channels.
        getHolder().setFormat(PixelFormat.RGBA_8888);
        getHolder().addCallback(this);setClickable(true);setFocusable(true);setWillNotDraw(false);
        setContentDescription("黑白取景器。点按画面中的位置对焦，双击可在中央对焦。");
        markPaint.setColor(StudioUi.MARK_LIGHT);markPaint.setStyle(Paint.Style.STROKE);
        markPaint.setStrokeWidth(Math.max(2f,density));
        focusPaint.setColor(StudioUi.ACCENT);focusPaint.setStyle(Paint.Style.STROKE);
        focusPaint.setStrokeWidth(3f*density);
    }
    void begin(long generation,Focus listener){active=generation;focus=listener;drawn=null;}
    void expect(FinderLease.Look look){expected=look;}
    void end(){active=-1;expected=null;focus=null;drawn=null;}
    void releaseBuffers(){
        if(bitmap!=null){bitmap.recycle();bitmap=null;}
        bytes=new byte[0];
        pixels=new int[0];
    }
    @Override public void surfaceCreated(SurfaceHolder holder){available=true;}
    @Override public void surfaceChanged(SurfaceHolder holder,int format,int w,int h){}
    @Override public void surfaceDestroyed(SurfaceHolder holder){available=false;drawn=null;}
    @Override protected void onFocusChanged(boolean gainFocus,int direction,Rect previouslyFocusedRect){
        super.onFocusChanged(gainFocus,direction,previouslyFocusedRect);
        invalidate();
    }
    @Override public void onDrawForeground(Canvas canvas){
        super.onDrawForeground(canvas);
        if(isFocused()){
            float half=focusPaint.getStrokeWidth()*.5f;
            canvas.drawRect(half,half,getWidth()-half,getHeight()-half,focusPaint);
        }
    }
    @Override public boolean onTouchEvent(MotionEvent e) {
        if(e.getActionMasked()==MotionEvent.ACTION_UP) {touchX=e.getX();touchY=e.getY();return performClick();}
        return true;
    }
    @Override public boolean performClick() {
        super.performClick(); Mapping m=drawn;Focus action=focus;
        float px=touchX,py=touchY;touchX=touchY=Float.NaN;
        if(m==null || action==null) return true;
        if(Float.isNaN(px)){px=m.centerX();py=m.centerY();}
        if(!m.contains(px,py)) return true;
        int x=Math.min(m.upright.w-1,(int)((px-m.left)/m.shownWidth()*m.upright.w));
        int y=Math.min(m.upright.h-1,(int)((py-m.top)/m.shownHeight()*m.upright.h));
        markX=px;markY=py;
        markDuration=ValueAnimator.areAnimatorsEnabled()?750L:300L;
        markTime=SystemClock.elapsedRealtime();
        action.at(m.cropLeft+m.upright.sx(x,y)+.5f,m.cropTop+m.upright.sy(x,y)+.5f,m.width,m.height);
        return true;
    }
    /** ImageProxy.RGBA_8888 is explicitly R,G,B,A in increasing byte indices; never reinterpret
     * the backing bytes as Android ARGB ints. Respect crop rectangle, both strides and position. */
    boolean drawFrame(ImageProxy image,FinderLease.Look look) {
        long generation=look.generation;
        if(!available || active!=generation || expected!=look || !getHolder().getSurface().isValid()) return false;
        Recipe recipe=look.recipe;
        cropRect.set(image.getCropRect());
        if(cropRect.isEmpty()) return false;
        Upright map=new Upright(cropRect.width(),cropRect.height(),Upright.fromClockwise(image.getImageInfo().getRotationDegrees()));
        int sample=Math.max(1,(Math.max(map.w,map.h)+719)/720);
        int w=(map.w+sample-1)/sample,h=(map.h+sample-1)/sample;
        if(bitmap==null || bitmap.getWidth()!=w || bitmap.getHeight()!=h){
            if(bitmap!=null) bitmap.recycle();
            bitmap=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888); pixels=new int[w*h];
        }
        ImageProxy.PlaneProxy p=image.getPlanes()[0];
        ByteBuffer b=p.getBuffer().duplicate();
        int ps=p.getPixelStride(), rs=p.getRowStride(), offset=b.position();
        boolean copy=b.remaining()<=4*1024*1024;
        if(copy) {
            if(bytes.length<b.remaining()) bytes=new byte[b.remaining()];
            b.get(bytes,0,b.remaining());offset=0;
        }
        int step=map.orientation==6?-rs:map.orientation==8?rs:map.orientation==3?-ps:ps;
        int limit=copy?bytes.length:b.limit();
        int at=0;
        for(int y=0;y<h;y++) {
            int yy=y*sample;
            int i=offset+(cropRect.top+map.sy(0,yy))*rs+(cropRect.left+map.sx(0,yy))*ps;
            for(int x=0;x<w;x++,i+=step*sample) {
                int r,g,blue;
                if(i<0 || i+2>=limit){r=0;g=0;blue=0;}
                else if(copy){r=bytes[i]&255;g=bytes[i+1]&255;blue=bytes[i+2]&255;}
                else {r=b.get(i)&255;g=b.get(i+1)&255;blue=b.get(i+2)&255;}
                int v=recipe.film.gray(r,g,blue,x*sample,yy);
                pixels[at++]=0xff000000|v*0x010101;
            }
        }
        if(active!=generation || expected!=look || !available) return false;
        bitmap.setPixels(pixels,0,w,0,0,w,h);
        Canvas c=null;
        try {
            c=getHolder().lockCanvas();
            if(c==null) return false;
            c.drawColor(StudioUi.FINDER_BG);
            if(active!=generation || expected!=look || !available) return false;
            float s=Math.min((float)c.getWidth()/map.w,(float)c.getHeight()/map.h);
            float ww=s*map.w,hh=s*map.h,l=(c.getWidth()-ww)/2,t=(c.getHeight()-hh)/2;
            dstRect.set(l,t,l+ww,t+hh);
            c.drawBitmap(bitmap,null,dstRect,imagePaint);
            drawn=new Mapping(dstRect,cropRect,map,image.getWidth(),image.getHeight());
            if(SystemClock.elapsedRealtime()-markTime<markDuration) {
                float radius=17f*density;
                c.drawCircle(markX,markY,radius,markPaint);
            }
            return true;
        } finally {if(c!=null)getHolder().unlockCanvasAndPost(c);}
    }
}
