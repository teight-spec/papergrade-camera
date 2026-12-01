package studio.papergrade.camera;

import java.util.Locale;

/** Paired 32-bucket display histogram, deliberately independent of Android UI and JPEG metadata. */
final class TonalHistogram {
    static final int BINS=32;
    static final int MAX_AXIS=128;
    final int samples;
    private final int[] neutral,printed;

    private TonalHistogram(int[] neutral,int[] printed,int samples){
        this.neutral=neutral;this.printed=printed;this.samples=samples;
    }
    static int count(int extent){
        if(extent<=0)throw new IllegalArgumentException("Empty tonal axis");
        return Math.min(extent,MAX_AXIS);
    }
    static int center(int index,int extent){
        int points=count(extent);
        if(index<0 || index>=points)throw new IllegalArgumentException("Tonal sample outside axis");
        return (int)((2L*index+1)*extent/(2L*points));
    }
    int at(boolean reference,int bin){return (reference?neutral:printed)[bin];}
    int sharedCeilingPercent(){
        int peak=0;
        for(int i=0;i<BINS;i++)peak=Math.max(peak,Math.max(neutral[i],printed[i]));
        // Round the shared bucket-weight ceiling UP to a labeled 5% grid, never normalize separately.
        return Math.max(5,5*((peak*20+samples-1)/samples));
    }
    String percent(boolean reference,int bin){
        int pixels=at(reference,bin);
        if(pixels>0 && 1000L*pixels<samples)return "<0.1%";
        return String.format(Locale.ROOT,"%.1f%%",100d*pixels/samples);
    }
    static final class Rows {
        private final int width,height,nx,ny;
        private final int[] a=new int[BINS],b=new int[BINS];
        private int next;
        Rows(int width,int height){this.width=width;this.height=height;nx=count(width);ny=count(height);}
        boolean needs(int y){return next<ny && y==center(next,height);}
        void accept(int y,int[] reference,int[] print){
            if(!needs(y) || reference.length!=width || print.length!=width)
                throw new IllegalArgumentException("Unmatched tonal sample row");
            for(int i=0;i<nx;i++){
                int x=center(i,width);
                a[(reference[x]&255)>>>3]++;
                b[(print[x]&255)>>>3]++;
            }
            next++;
        }
        TonalHistogram finish(){
            if(next!=ny)throw new IllegalStateException("Incomplete tonal pair");
            return new TonalHistogram(a,b,nx*ny); // Rows cannot be accepted after the last y.
        }
    }
}
