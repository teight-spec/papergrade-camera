package studio.papergrade.camera;

import org.junit.Test;
import static org.junit.Assert.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.Random;
import java.util.zip.CRC32;
import java.util.zip.InflaterInputStream;

/** Portable JVM tests. No simulated camera is treated as hardware evidence. */
public final class PrintMathTest {
    @Test public void eightExifOrientationsAndStridedBands() {
        String[] expected={"ABCDEF","CBAFED","FEDCBA","DEFABC","ADBECF","DAEBFC","FCEBDA","CFBEAD"};
        for(int n=1;n<=8;n++){
            Upright m=new Upright(3,2,n);
            StringBuilder got=new StringBuilder();
            for(int y=0;y<m.h;y++){
                int ax=m.sx(0,y),ay=m.sy(0,y),bx=m.sx(m.w-1,y),by=m.sy(m.w-1,y);
                int l=Math.min(ax,bx),t=Math.min(ay,by),w=Math.abs(bx-ax)+1,h=Math.abs(by-ay)+1;
                char[] band=new char[w*h];
                for(int yy=0;yy<h;yy++) for(int xx=0;xx<w;xx++)band[yy*w+xx]="ABCDEF".charAt((t+yy)*3+l+xx);
                int i=(ay-t)*w+ax-l;
                for(int x=0;x<m.w;x++,i+=m.rowStep(w))got.append(band[i]);
            }
            assertEquals("orientation "+n,expected[n-1],got.toString());
        }
    }
    @Test public void streamedPngDecodesExactlyAndHasNoMetadataPayload() throws Exception {
        int w=333,h=307;byte[] gray=new byte[w*h];new Random(9301).nextBytes(gray);
        ByteArrayOutputStream png=new ByteArrayOutputStream();
        try(GrayPng write=new GrayPng(png,w,h)){
            byte[] line=new byte[w];
            for(int y=0;y<h;y++){System.arraycopy(gray,y*w,line,0,w);write.row(line);}
            write.finish();
        }
        DataInputStream in=new DataInputStream(new ByteArrayInputStream(png.toByteArray()));
        assertEquals(0x89504e470d0a1a0aL,in.readLong());
        int idat=0;boolean end=false,ihdr=false,srgb=false;
        ByteArrayOutputStream z=new ByteArrayOutputStream();
        while(!end){
            int len=in.readInt();byte[] name=new byte[4],data=new byte[len];in.readFully(name);in.readFully(data);
            CRC32 crc=new CRC32();crc.update(name);crc.update(data);assertEquals((int)crc.getValue(),in.readInt());
            switch(new String(name,StandardCharsets.US_ASCII)){
                case "IHDR": DataInputStream head=new DataInputStream(new ByteArrayInputStream(data));
                    assertFalse(ihdr);ihdr=true;assertEquals(w,head.readInt());assertEquals(h,head.readInt());
                    assertEquals(8,head.readUnsignedByte());assertEquals(0,head.readUnsignedByte()); // Gray, not indexed/RGB.
                    assertEquals(0,head.readUnsignedByte());assertEquals(0,head.readUnsignedByte());assertEquals(0,head.readUnsignedByte());break;
                case "sRGB":srgb=true;assertArrayEquals(new byte[]{0},data);break;
                case "IDAT":idat++;z.write(data);break;
                case "IEND":end=true;assertEquals(0,len);break;
                default:fail("Unexpected ancillary data");
            }
        }
        assertTrue(ihdr && srgb && idat>1);assertEquals(-1,in.read());
        try(DataInputStream scan=new DataInputStream(new InflaterInputStream(new ByteArrayInputStream(z.toByteArray())))){
            byte[] output=new byte[gray.length];
            for(int y=0;y<h;y++){
                assertEquals(1,scan.readUnsignedByte());int left=0;
                for(int x=0;x<w;x++){left=(left+scan.readUnsignedByte())&255;output[y*w+x]=(byte)left;}
            }
            assertArrayEquals(gray,output);assertEquals(-1,scan.read());
        }
    }
    @Test public void incompletePrintCannotBeFinished() throws Exception {
        try(GrayPng png=new GrayPng(new ByteArrayOutputStream(),3,2)){
            png.row(new byte[3]);
            assertThrows(IOException.class,png::finish);
            assertThrows(IOException.class,()->png.row(new byte[2]));
        }
    }
}
