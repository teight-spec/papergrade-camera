package studio.papergrade.camera;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BitmapRegionDecoder;
import android.graphics.ColorSpace;
import android.graphics.Rect;
import android.media.ExifInterface;
import android.os.Build;
import java.io.File;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.io.OutputStream;

/** All methods run off the UI thread. No source metadata is ever written to a print. */
final class Darkroom {
    interface Cancel { boolean requested(); }
    interface Progress { void percent(int value); }
    static final Cancel NEVER = () -> false;
    static void check(Cancel cancel) throws InterruptedIOException {
        if(cancel.requested() || Thread.currentThread().isInterrupted()) throw new InterruptedIOException("Cancelled");
    }
    static BitmapFactory.Options colors() {
        BitmapFactory.Options o=new BitmapFactory.Options();
        o.inPreferredConfig=Bitmap.Config.ARGB_8888;
        o.inPreferredColorSpace=ColorSpace.get(ColorSpace.Named.SRGB);
        o.inScaled=false;
        return o;
    }
    /** One small sRGB decode backs the print proof and all four real test strips. */
    static final class Plate {
        final Upright full,small;final int[] pixels;
        Plate(Upright full,Upright small,int[] pixels) {this.full=full;this.small=small;this.pixels=pixels;}
        // Box-reduce once before proofing the four strips: fine railings / window grids should
        // not turn into four aliased patterns. These are display proofs, not exported pixels.
        Plate downsampleForStrips(int maxEdge,Cancel cancel) throws IOException {
            double scale=Math.min(1d,(double)maxEdge/Math.max(small.w,small.h));
            if(scale==1)return this;
            int w=Math.max(1,(int)Math.round(small.w*scale)),h=Math.max(1,(int)Math.round(small.h*scale));
            int[] out=new int[w*h];int step=small.rowStep(small.sw);
            for(int y=0;y<h;y++){
                if((y&7)==0)check(cancel);
                int top=y*small.h/h,bottom=Math.max(top+1,(y+1)*small.h/h);
                for(int x=0;x<w;x++){
                    int left=x*small.w/w,right=Math.max(left+1,(x+1)*small.w/w);
                    int r=0,g=0,b=0,n=(right-left)*(bottom-top);
                    for(int sy=top;sy<bottom;sy++){
                        int at=small.sy(left,sy)*small.sw+small.sx(left,sy);
                        for(int sx=left;sx<right;sx++,at+=step){
                            int p=pixels[at];r+=(p>>>16)&255;g+=(p>>>8)&255;b+=p&255;
                        }
                    }
                    out[y*w+x]=0xff000000|((r+n/2)/n)<<16|((g+n/2)/n)<<8|((b+n/2)/n);
                }
            }
            return new Plate(full,new Upright(w,h,1),out);
        }
        Bitmap paint(int maxEdge, Recipe recipe, Cancel cancel) throws IOException {
            double scale=Math.min(1d,(double)maxEdge/Math.max(small.w,small.h));
            int w=Math.max(1,(int)Math.round(small.w*scale)),h=Math.max(1,(int)Math.round(small.h*scale));
            Bitmap print=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888);
            boolean ok=false;
            try {
                int step=small.rowStep(small.sw);
                int[] row=new int[w],indexOffset=new int[w],xx=new int[w];
                for(int x=0;x<w;x++) {
                    indexOffset[x]=(int)((long)x*small.w/w)*step;
                    xx[x]=(int)((long)x*full.w/w);
                }
                for(int y=0;y<h;y++) {
                    if((y&15)==0) check(cancel);
                    int sy=(int)((long)y*small.h/h),yy=(int)((long)y*full.h/h);
                    int base=small.sy(0,sy)*small.sw+small.sx(0,sy);
                    for(int x=0;x<w;x++) row[x]=recipe.film.pixel(pixels[base+indexOffset[x]],xx[x],yy);
                    print.setPixels(row,0,w,0,y,w,1);
                }
                ok=true;return print;
            } finally {if(!ok)print.recycle();}
        }
    }
    static final class Source {
        final File jpeg;
        final Upright layout;
        Source(File jpeg) throws IOException {
            this.jpeg=jpeg;
            BitmapFactory.Options bounds=new BitmapFactory.Options();
            bounds.inJustDecodeBounds=true;
            BitmapFactory.decodeFile(jpeg.getAbsolutePath(),bounds);
            if(!"image/jpeg".equals(bounds.outMimeType) || bounds.outWidth<=0 || bounds.outHeight<=0)
                throw new IOException("底片不是可读的 JPEG");
            ExifInterface exif=new ExifInterface(jpeg.getAbsolutePath());
            layout=new Upright(bounds.outWidth,bounds.outHeight,
                    exif.getAttributeInt(ExifInterface.TAG_ORIENTATION,ExifInterface.ORIENTATION_NORMAL));
        }
        Bitmap preview(int maxEdge, Recipe recipe, Cancel cancel) throws IOException {
            return plate(maxEdge,cancel).paint(maxEdge,recipe,cancel);
        }
        Plate plate(int maxEdge,Cancel cancel) throws IOException {
            check(cancel);
            BitmapFactory.Options o=colors();
            o.inSampleSize=1;
            while((Math.max(layout.sw,layout.sh)+o.inSampleSize-1)/o.inSampleSize>maxEdge)
                o.inSampleSize*=2;
            Bitmap raw=BitmapFactory.decodeFile(jpeg.getAbsolutePath(),o);
            if(raw==null) throw new IOException("底片读取失败");
            try {
                Upright small=new Upright(raw.getWidth(),raw.getHeight(),layout.orientation);
                int[] pixels=new int[small.sw*small.sh];
                raw.getPixels(pixels,0,small.sw,0,0,small.sw,small.sh);
                return new Plate(layout,small,pixels);
            } finally {raw.recycle();}
        }

        /** Native resolution. At large sizes only a source region, an ARGB band and a grey row live
         * together. A modest device may take longer when a rotated JPEG needs vertical regions. */
        @SuppressWarnings("deprecation") // Two-argument constructor is the API 29–30 path.
        void print(OutputStream out, Recipe recipe, Cancel cancel, Progress progress) throws IOException {
            check(cancel);
            int width=layout.w, height=layout.h;
            int rows=Math.max(1,Math.min(256,384*1024/width));
            int[] argb=new int[width*rows];
            byte[] gray=new byte[width];
            Bitmap full=null;
            BitmapRegionDecoder regions=null;
            long heap=Runtime.getRuntime().maxMemory();
            long free=heap-(Runtime.getRuntime().totalMemory()-Runtime.getRuntime().freeMemory());
            long budget=Math.min(48L<<20,Math.min(heap/6,Math.max(0L,free-(36L<<20))/2));
            try (GrayPng png=new GrayPng(out,width,height)) {
                if((long)width*height*4<=budget) {
                    try {full=BitmapFactory.decodeFile(jpeg.getAbsolutePath(),colors());}
                    catch (OutOfMemoryError ignored) { /* Region decoder is the bounded fallback. */ }
                }
                if(full==null) {
                    String path=jpeg.getAbsolutePath();
                    regions=Build.VERSION.SDK_INT>=31?BitmapRegionDecoder.newInstance(path):BitmapRegionDecoder.newInstance(path,false);
                }
                if(full==null && regions==null) throw new IOException("无法读取底片分区");
                int last=-1;
                for(int y0=0;y0<height;y0+=rows) {
                    check(cancel);
                    int y1=Math.min(height,y0+rows)-1;
                    // Affine orthogonal map: opposite corners span the full encoded rectangle.
                    int ax=layout.sx(0,y0), ay=layout.sy(0,y0);
                    int bx=layout.sx(width-1,y1), by=layout.sy(width-1,y1);
                    Rect rect=new Rect(Math.min(ax,bx),Math.min(ay,by),Math.max(ax,bx)+1,Math.max(ay,by)+1);
                    int stride=rect.width();
                    if(full!=null) {
                        full.getPixels(argb,0,stride,rect.left,rect.top,rect.width(),rect.height());
                    } else {
                        Bitmap band=regions.decodeRegion(rect,colors());
                        if(band==null) throw new IOException("无法解码底片分区");
                        try {band.getPixels(argb,0,stride,0,0,rect.width(),rect.height());}
                        finally {band.recycle();}
                    }
                    int step=layout.rowStep(stride);
                    for(int y=y0;y<=y1;y++) {
                        if((y&15)==0) check(cancel);
                        int i=(layout.sy(0,y)-rect.top)*stride+layout.sx(0,y)-rect.left;
                        for(int x=0;x<width;x++,i+=step) {
                            int p=argb[i];
                            gray[x]=(byte)recipe.film.gray((p>>>16)&255,(p>>>8)&255,p&255,x,y);
                        }
                        png.row(gray);
                    }
                    int percent=(int)((long)(y1+1)*100/height);
                    if(percent/5!=last) {last=percent/5;progress.percent(percent);}
                }
                check(cancel);
                png.finish();
            } finally {
                if(full!=null) full.recycle();
                if(regions!=null) regions.recycle();
            }
        }
    }
}
