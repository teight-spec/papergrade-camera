import studio.papergrade.camera.PapergradeFilm;
import java.io.BufferedOutputStream;
public final class FilmTrace {
    public static void main(String[] args) throws Exception {
        BufferedOutputStream out=new BufferedOutputStream(System.out);
        for (int p=0;p<4;p++) for(int f=0;f<4;f++) for(int g=0;g<3;g++) for(int seed:new int[]{0x12345678,0xfffffff1}) {
            PapergradeFilm film=new PapergradeFilm(p,f,g,seed);
            for(int i=0;i<1536;i++){
                int r=(i<256?i:37*i+11)&255, z=(i<256?i:(17*i)^(i>>2))&255, b=(i<256?i:241-i*i+7*(i>>3))&255;
                int x=(i*311)%4259,y=(i*151)%3143;
                int v=film.gray(r,z,b,x,y);
                if (film.pixel(0xff000000 | (r<<16) | (z<<8) | b,x,y)!=(0xff000000|v*0x10101)) throw new AssertionError("export channels");
                out.write(v);
            }
        }
        out.flush();
    }
}
