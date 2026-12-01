import studio.papergrade.camera.PapergradeFilm;
import java.io.BufferedOutputStream;
public final class FilmTrace {
    public static void main(String[] args) throws Exception {
        BufferedOutputStream out=new BufferedOutputStream(System.out);
        if (args.length==1 && "--neutral".equals(args[0])) {
            for(int i=0;i<6144;i++) {
                int v=i&255, r,g,b;
                switch(i/256) {
                    case 0: r=g=b=v;break;
                    case 1: r=v;g=b=0;break;
                    case 2: g=v;r=b=0;break;
                    case 3: b=v;r=g=0;break;
                    default: r=(37*i+11)&255;g=((17*i)^(i>>2))&255;b=(241-i*i+7*(i>>3))&255;
                }
                out.write(PapergradeFilm.neutral(r,g,b));
            }
            out.flush();return;
        }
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
