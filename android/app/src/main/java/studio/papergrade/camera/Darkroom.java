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
    static final class TonePreview {
        final Bitmap reference;
        final TonalHistogram histogram;
        TonePreview(Bitmap reference,TonalHistogram histogram){this.reference=reference;this.histogram=histogram;}
    }
    static final class Proof {
        final Bitmap print;
        final TonePreview tone;
        Proof(Bitmap print,TonePreview tone){this.print=print;this.tone=tone;}
    }
    static final int STRIP_EDGE=170;
    static final class StripProofs {
        final StripWindow window;
        final Bitmap[] cards;
        StripProofs(StripWindow window,Bitmap[] cards){this.window=window;this.cards=cards;}
        void recycle(){for(Bitmap b:cards)if(b!=null)b.recycle();}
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
        /** From the existing decoded plate only. Four papers share one RGB crop/reduction. */
        StripProofs strips(int region,Recipe look,Cancel cancel) throws IOException {
            check(cancel);
            StripWindow box=StripWindow.in(full.w,full.h,region);
            Bitmap[] cards=new Bitmap[Recipe.PAPERS.length];
            StripProofs result=new StripProofs(box,cards);
            boolean complete=false;
            try {
                if(region==0){
                    // Preserve the ordinary whole-frame strip raster and its fit.
                    Plate reduced=downsampleForStrips(STRIP_EDGE,cancel);
                    for(int p=0;p<cards.length;p++)cards[p]=reduced.paint(STRIP_EDGE,look.change(0,p),cancel);
                }else{
                    StripSamples reduced=sampleWindow(box,cancel);
                    for(int p=0;p<cards.length;p++)cards[p]=reduced.paper(look.change(0,p),cancel);
                }
                check(cancel);complete=true;return result;
            }finally{if(!complete)result.recycle();}
        }
        private StripSamples sampleWindow(StripWindow box,Cancel cancel) throws IOException {
            double scale=Math.min(Math.min((double)small.w/full.w,(double)small.h/full.h),
                    (double)STRIP_EDGE/Math.max(box.w,box.h));
            int w=Math.max(1,(int)Math.round(box.w*scale)),h=Math.max(1,(int)Math.round(box.h*scale));
            int[] output=new int[w*h];int step=small.rowStep(small.sw);
            double dx=(double)small.w/full.w,dy=(double)small.h/full.h;
            for(int y=0;y<h;y++){
                if((y&7)==0)check(cancel);
                double beginY=(box.y+(double)box.h*y/h)*dy,endY=(box.y+(double)box.h*(y+1)/h)*dy;
                int top=Math.max(0,(int)Math.floor(beginY)),endRow=Math.min(small.h,(int)Math.ceil(endY));
                for(int x=0;x<w;x++){
                    double beginX=(box.x+(double)box.w*x/w)*dx,endX=(box.x+(double)box.w*(x+1)/w)*dx;
                    int left=Math.max(0,(int)Math.floor(beginX)),endCol=Math.min(small.w,(int)Math.ceil(endX));
                    double r=0,g=0,b=0,total=0;
                    for(int sy=top;sy<endRow;sy++){
                        double wy=Math.min(endY,sy+1)-Math.max(beginY,sy);
                        int at=small.sy(left,sy)*small.sw+small.sx(left,sy);
                        for(int sx=left;sx<endCol;sx++,at+=step){
                            double weight=wy*(Math.min(endX,sx+1)-Math.max(beginX,sx));
                            int p=pixels[at];r+=weight*((p>>>16)&255);g+=weight*((p>>>8)&255);b+=weight*(p&255);
                            total+=weight;
                        }
                    }
                    output[y*w+x]=0xff000000|((int)Math.round(r/total)<<16)
                            |((int)Math.round(g/total)<<8)|(int)Math.round(b/total);
                }
            }
            return new StripSamples(box,w,h,output);
        }
        private static final class StripSamples {
            final StripWindow box;final int w,h;final int[] pixels;
            StripSamples(StripWindow box,int w,int h,int[] pixels){this.box=box;this.w=w;this.h=h;this.pixels=pixels;}
            Bitmap paper(Recipe look,Cancel cancel) throws IOException {
                check(cancel);
                Bitmap b=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888);boolean okay=false;
                try{
                    int[] row=new int[w],xx=new int[w];
                    for(int x=0;x<w;x++)xx[x]=box.x+(int)((long)x*box.w/w);
                    for(int y=0;y<h;y++){
                        if((y&15)==0)check(cancel);
                        int yy=box.y+(int)((long)y*box.h/h);
                        for(int x=0;x<w;x++)row[x]=look.film.pixel(pixels[y*w+x],xx[x],yy);
                        b.setPixels(row,0,w,0,y,w,1);
                    }
                    okay=true;return b;
                }finally{if(!okay)b.recycle();}
            }
        }
        Bitmap paint(int maxEdge,Recipe recipe,Cancel cancel) throws IOException {
            return proof(maxEdge,recipe,false,cancel).print;
        }
        Proof proof(int maxEdge,Recipe recipe,boolean withTone,Cancel cancel) throws IOException {
            check(cancel);
            double scale=Math.min(1d,(double)maxEdge/Math.max(small.w,small.h));
            int w=Math.max(1,(int)Math.round(small.w*scale)),h=Math.max(1,(int)Math.round(small.h*scale));
            Bitmap print=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888),reference=null;
            boolean ok=false;
            try {
                Grid grid=new Grid(w,h);
                int[] row=new int[w];
                int[] blank=withTone?new int[w]:null;
                TonalHistogram.Rows bins=withTone?new TonalHistogram.Rows(w,h):null;
                if(withTone)reference=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888);
                for(int y=0;y<h;y++) {
                    if((y&15)==0)check(cancel);
                    int yy=(int)((long)y*full.h/h),base=grid.base(y);
                    if(bins==null){
                        for(int x=0;x<w;x++)row[x]=recipe.film.pixel(pixels[base+grid.offset[x]],grid.fullX[x],yy);
                    }else{
                        for(int x=0;x<w;x++){
                            int raw=pixels[base+grid.offset[x]];
                            row[x]=recipe.film.pixel(raw,grid.fullX[x],yy);
                            blank[x]=neutralPixel(raw);
                        }
                        reference.setPixels(blank,0,w,0,y,w,1);
                        if(bins.needs(y))bins.accept(y,blank,row);
                    }
                    print.setPixels(row,0,w,0,y,w,1);
                }
                check(cancel);
                Proof result=new Proof(print,bins==null?null:new TonePreview(reference,bins.finish()));
                ok=true;return result;
            } finally {
                if(!ok){print.recycle();if(reference!=null)reference.recycle();}
            }
        }

        /** Expand after a normal proof is already visible. The existing print is neither decoded
         * nor repainted. Use its actual displayed samples, and the same sRGB grid for the reference. */
        TonePreview compare(Bitmap displayed,Cancel cancel) throws IOException {
            check(cancel);
            int w=displayed.getWidth(),h=displayed.getHeight();
            Bitmap reference=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888);
            boolean ok=false;
            try {
                Grid grid=new Grid(w,h);
                int[] blank=new int[w],printRow=new int[w];
                TonalHistogram.Rows bins=new TonalHistogram.Rows(w,h);
                for(int y=0;y<h;y++){
                    if((y&15)==0)check(cancel);
                    int base=grid.base(y);
                    for(int x=0;x<w;x++)blank[x]=neutralPixel(pixels[base+grid.offset[x]]);
                    reference.setPixels(blank,0,w,0,y,w,1);
                    if(bins.needs(y)){
                        displayed.getPixels(printRow,0,w,0,y,w,1);
                        bins.accept(y,blank,printRow);
                    }
                }
                check(cancel);
                TonePreview result=new TonePreview(reference,bins.finish());
                ok=true;return result;
            }finally{if(!ok)reference.recycle();}
        }
        private static int neutralPixel(int raw){
            int gray=PapergradeFilm.neutral((raw>>>16)&255,(raw>>>8)&255,raw&255);
            return 0xff000000|gray*0x010101;
        }
        private final class Grid {
            final int h;
            final int[] offset,fullX;
            Grid(int w,int h){
                this.h=h;offset=new int[w];fullX=new int[w];int step=small.rowStep(small.sw);
                for(int x=0;x<w;x++){
                    offset[x]=(int)((long)x*small.w/w)*step;
                    fullX[x]=(int)((long)x*full.w/w);
                }
            }
            int base(int y){
                int sy=(int)((long)y*small.h/h);
                return small.sy(0,sy)*small.sw+small.sx(0,sy);
            }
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
