package studio.papergrade.camera;

/** Upright, half-open source-pixel edges; this is a view preference, never a recipe or crop. */
final class StripWindow {
    static final String[] LABELS={"整张","左上","上方","右上","左侧","中央","右侧","左下","下方","右下"};
    final int x,y,w,h;
    private StripWindow(int x,int y,int w,int h){this.x=x;this.y=y;this.w=w;this.h=h;}
    static StripWindow in(int width,int height,int region){
        if(width<1 || height<1 || region<0 || region>=LABELS.length)
            throw new IllegalArgumentException("Invalid upright frame or strip position");
        if(region==0)return new StripWindow(0,0,width,height);
        int dw=(int)((3L*width+7)/8),dh=(int)((3L*height+7)/8);
        int col=(region-1)%3,row=(region-1)/3;
        return new StripWindow((int)((long)(width-dw)*col/2),(int)((long)(height-dh)*row/2),dw,dh);
    }
}
