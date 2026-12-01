package studio.papergrade.camera;

import java.nio.ByteBuffer;
import java.security.MessageDigest;
import java.util.Locale;
import org.junit.Test;
import static org.junit.Assert.*;

public final class TonalHistogramTest {
    @Test public void rampWithOnlyBinCentresAndEndpointBoundaries() {
        TonalHistogram bins=make(256,3,(x,y)->x,(x,y)->255-x);
        for(int b=0;b<32;b++){
            assertEquals("pair uses 128 every-other-code cell centers",12,bins.at(true,b));
            assertEquals(12,bins.at(false,b));
        }
        assertEquals(384,bins.samples);
        assertEquals(5,bins.sharedCeilingPercent());
        assertEquals("3.1%",bins.percent(true,0));
        TonalHistogram edges=make(8,1,(x,y)->new int[]{0,7,8,9,246,247,248,255}[x],(x,y)->128);
        assertEquals(2,edges.at(true,0));assertEquals(2,edges.at(true,31));
        assertEquals(2,edges.at(true,1));assertEquals(2,edges.at(true,30));
        assertEquals(8,edges.at(false,16));assertEquals(100,edges.sharedCeilingPercent());
    }
    @Test public void singletonTallAndWideCellsHaveSameCountAcrossTraces() {
        TonalHistogram one=make(1,1,(x,y)->7,(x,y)->248);
        assertEquals(1,one.samples);assertEquals(1,one.at(true,0));assertEquals(1,one.at(false,31));
        TonalHistogram tall=make(1,513,(x,y)->y&255,(x,y)->x+y%9);
        TonalHistogram wide=make(513,1,(x,y)->x&255,(x,y)->y+x%9);
        assertEquals(128,tall.samples);assertEquals(128,wide.samples);
        for(int i=0;i<32;i++){
            assertEquals(tall.at(true,i),wide.at(true,i));assertEquals(tall.at(false,i),wide.at(false,i));
        }
        assertEquals(2,TonalHistogram.center(0,513));
        assertEquals(510,TonalHistogram.center(127,513));
        assertEquals(0,TonalHistogram.center(0,1));
        assertTrue(TonalHistogram.center(127,Integer.MAX_VALUE)<Integer.MAX_VALUE);
        assertThrows(IllegalArgumentException.class,()->TonalHistogram.count(0));
        assertThrows(IllegalStateException.class,()->new TonalHistogram.Rows(1,1).finish());
        TonalHistogram tiny=make(128,128,(x,y)->x==0 && y==0?0:64,(x,y)->64);
        assertEquals("<0.1%",tiny.percent(true,0));assertEquals("0.0%",tiny.percent(false,0));
    }
    @Test public void chromaticSharedOracleIsByteExactAndChangingLookDoesNotChangeNeutral() throws Exception {
        PapergradeFilm soft=new PapergradeFilm(1,0,0,0),hardGreen=new PapergradeFilm(2,3,0,0);
        Code base=(x,y)->{
            int[] c=rgb(x,y);return PapergradeFilm.neutral(c[0],c[1],c[2]);
        };
        TonalHistogram a=make(137,83,base,(x,y)->gray(soft,x,y));
        TonalHistogram b=make(137,83,base,(x,y)->gray(hardGreen,x,y));
        assertEquals(10624,a.samples);assertEquals(a.samples,b.samples);
        assertEquals("41f27b8989899d3e9c058e61cadd4fdb6ce40320c472050c7e1d1bb34697a35d",signature(a));
        assertEquals("a3064de971248ca5f6f48394e5fa3bbfc6f8a6205e200062ab7b1b99a5b72e9e",signature(b));
        boolean changed=false;
        for(int i=0;i<32;i++){
            assertEquals(a.at(true,i),b.at(true,i));
            changed|=a.at(false,i)!=b.at(false,i);
        }
        assertTrue(changed);
    }
    private static int gray(PapergradeFilm e,int x,int y){
        int[] c=rgb(x,y);return e.gray(c[0],c[1],c[2],x,y);
    }
    private static int[] rgb(int x,int y){
        int k=Math.min(y,82-y);
        return new int[]{(17*x+3*k)&255,(5*x+9*k)&255,(7*x+190-3*k)&255};
    }
    private static String signature(TonalHistogram h) throws Exception {
        ByteBuffer stream=ByteBuffer.allocate(64*4);
        for(boolean base:new boolean[]{true,false})for(int i=0;i<32;i++)stream.putInt(h.at(base,i));
        byte[] digest=MessageDigest.getInstance("SHA-256").digest(stream.array());
        StringBuilder out=new StringBuilder();
        for(byte b:digest)out.append(String.format(Locale.ROOT,"%02x",b&255));
        return out.toString();
    }
    private interface Code{int at(int x,int y);}
    private static TonalHistogram make(int w,int h,Code a,Code b){
        TonalHistogram.Rows bins=new TonalHistogram.Rows(w,h);
        int[] x=new int[w],y=new int[w];
        for(int r=0;r<h;r++)if(bins.needs(r)){
            for(int c=0;c<w;c++){x[c]=a.at(c,r);y[c]=b.at(c,r);}
            bins.accept(r,x,y);
        }
        return bins.finish();
    }
}
