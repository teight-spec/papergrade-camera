package studio.papergrade.camera;

import android.graphics.Bitmap;
import java.util.Locale;
import static org.junit.Assert.*;

/** Sample the real bitmap delivered to a view, without using production bins or sampling helpers. */
final class ProofPixels {
    static int[] distribution(Bitmap shown){
        int w=shown.getWidth(),h=shown.getHeight();
        int nx=Math.min(128,w),ny=Math.min(128,h);
        int[] count=new int[32];
        for(int iy=0;iy<ny;iy++){
            int y=(int)(((iy+.5)*h)/ny);
            for(int ix=0;ix<nx;ix++){
                int x=(int)(((ix+.5)*w)/nx),p=shown.getPixel(x,y);
                int v=p&255;
                assertEquals("Display proof must be fully opaque and achromatic",0xff000000|v*0x010101,p);
                count[v/8]++;
            }
        }
        return count;
    }
    static String endpoint(int[] bins,int i){
        int total=0;for(int n:bins)total+=n;
        double percent=100d*bins[i]/total;
        return percent>0 && percent<.1?"<0.1%":String.format(Locale.ROOT,"%.1f%%",percent);
    }
    private ProofPixels(){}
}
