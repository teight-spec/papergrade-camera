package studio.papergrade.camera;

import org.junit.Test;
import static org.junit.Assert.*;

public final class StripWindowTest {
    @Test public void standardAxesFollowSharedCentresAndPreserveLastPixel(){
        assertArrayEquals(new String[]{"整张","左上","上方","右上","左侧","中央","右侧","左下","下方","右下"},StripWindow.LABELS);
        check(StripWindow.in(240,360,0),0,0,240,360);
        check(StripWindow.in(240,360,1),0,0,90,135);
        check(StripWindow.in(240,360,5),75,112,90,135);
        check(StripWindow.in(240,360,9),150,225,90,135);
        check(StripWindow.in(360,240,3),225,0,135,90);
        check(StripWindow.in(360,240,7),0,150,135,90);
        check(StripWindow.in(13,17,5),4,5,5,7);
        check(StripWindow.in(13,17,9),8,10,5,7);
    }
    @Test public void singletonTwoPixelAndLargeAxesNeverEmptyOrOverflow(){
        check(StripWindow.in(1,1,9),0,0,1,1);
        check(StripWindow.in(2,2,1),0,0,1,1);
        check(StripWindow.in(2,2,9),1,1,1,1);
        StripWindow large=StripWindow.in(Integer.MAX_VALUE,3,9);
        assertEquals(Integer.MAX_VALUE,large.x+large.w);assertEquals(3,large.y+large.h);
        assertThrows(IllegalArgumentException.class,()->StripWindow.in(0,3,0));
        assertThrows(IllegalArgumentException.class,()->StripWindow.in(1,1,10));
    }
    private static void check(StripWindow actual,int x,int y,int w,int h){
        assertArrayEquals(new int[]{x,y,w,h},new int[]{actual.x,actual.y,actual.w,actual.h});
    }
}
