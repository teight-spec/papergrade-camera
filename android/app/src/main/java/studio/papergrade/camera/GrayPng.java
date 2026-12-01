package studio.papergrade.camera;

import java.io.DataOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.zip.CRC32;
import java.util.zip.Deflater;
import java.util.zip.DeflaterOutputStream;

/** A bounded-memory PNG writer: color type 0 (one true grey sample), incremental IDATs, no EXIF.
 * No third-party codec. The sRGB chunk declares the film engine's transfer curve. */
final class GrayPng implements AutoCloseable {
    private final DataOutputStream out;
    private final Deflater zlib = new Deflater(3);
    private final DeflaterOutputStream compressed;
    private final int width, height;
    private final byte[] filtered;
    private int rows;
    private boolean done;

    GrayPng(OutputStream dest, int width, int height) throws IOException {
        if (width<1 || height<1) throw new IllegalArgumentException("Empty PNG");
        this.width=width; this.height=height; this.filtered=new byte[width+1];
        out=new DataOutputStream(dest);
        try {
            out.write(new byte[]{(byte)137,80,78,71,13,10,26,10});
            byte[] hdr=new byte[13];
            int32(hdr,0,width); int32(hdr,4,height); hdr[8]=8;
            chunk("IHDR",hdr,0,hdr.length);
            chunk("sRGB",new byte[]{0},0,1);
        } catch (IOException e) { zlib.end(); throw e; }
        OutputStream idat=new OutputStream() {
            @Override public void write(int b) throws IOException { write(new byte[]{(byte)b},0,1); }
            @Override public void write(byte[] a,int off,int len) throws IOException {
                if(len>0) chunk("IDAT",a,off,len);
            }
        };
        compressed = new DeflaterOutputStream(idat,zlib,32*1024);
    }
    void row(byte[] gray) throws IOException {
        if(done || rows>=height || gray.length!=width) throw new IOException("Invalid PNG row");
        filtered[0]=1; // Sub filter: spatially adjacent grey samples tend to be close.
        int left=0;
        for(int x=0;x<width;x++) {
            int v=gray[x]&255; filtered[x+1]=(byte)(v-left); left=v;
        }
        compressed.write(filtered);
        rows++;
    }
    void finish() throws IOException {
        if(done || rows!=height) throw new IOException("Incomplete PNG");
        compressed.finish();
        chunk("IEND",new byte[0],0,0);
        out.flush(); done=true;
    }
    /** Abort is intentional unless finish() was explicitly reached. Caller owns dest. */
    @Override public void close() { zlib.end(); }
    private static void int32(byte[] a,int i,int v) {
        a[i]=(byte)(v>>>24); a[i+1]=(byte)(v>>>16); a[i+2]=(byte)(v>>>8); a[i+3]=(byte)v;
    }
    private void chunk(String type,byte[] buf,int off,int len) throws IOException {
        byte[] name=type.getBytes(StandardCharsets.US_ASCII);
        CRC32 crc=new CRC32(); crc.update(name); crc.update(buf,off,len);
        out.writeInt(len); out.write(name); out.write(buf,off,len); out.writeInt((int)crc.getValue());
    }
}
