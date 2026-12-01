package studio.papergrade.camera;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.*;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

/** Native controls, dynamic type and system accessibility. No rasterized UI text. */
final class StudioUi {
    static final int INK=0xff171816,DARK=0xff282a26,PAPER=0xffede9de,SOFT=0xffb9b9aa;
    static final int SUB=0xff5a5b50,LINE=0xff474940,ACCENT=0xffe68a6e,RED=0xff9d452e;
    static final int MATCH=ViewGroup.LayoutParams.MATCH_PARENT, WRAP=ViewGroup.LayoutParams.WRAP_CONTENT;
    final Context c;
    StudioUi(Context c){this.c=c;}
    int dp(float v){return Math.round(v*c.getResources().getDisplayMetrics().density);}
    String date(long time){return new SimpleDateFormat("yyyy.MM.dd  /  HH:mm",Locale.ROOT).format(new Date(time));}
    LinearLayout col(){LinearLayout v=new LinearLayout(c);v.setOrientation(LinearLayout.VERTICAL);return v;}
    LinearLayout line(){LinearLayout v=new LinearLayout(c);v.setOrientation(LinearLayout.HORIZONTAL);v.setGravity(Gravity.CENTER_VERTICAL);return v;}
    void pad(View v,int x,int y){v.setPadding(dp(x),dp(y),dp(x),dp(y));}
    LinearLayout.LayoutParams p(int w,int h){return new LinearLayout.LayoutParams(w<0?w:dp(w),h<0?h:dp(h));}
    LinearLayout.LayoutParams weight(boolean horizontal){return horizontal?new LinearLayout.LayoutParams(0,MATCH,1):new LinearLayout.LayoutParams(MATCH,0,1);}
    LinearLayout.LayoutParams flex(){return new LinearLayout.LayoutParams(0,WRAP,1);}
    TextView text(String s,int sp,int color) {
        TextView t=new TextView(c);t.setText(s);t.setTextSize(sp);t.setTextColor(color);
        t.setIncludeFontPadding(true);t.setFontFeatureSettings("tnum");return t;
    }
    TextView mono(String s,int sp,int color) {
        TextView t=text(s,sp,color);t.setTypeface(Typeface.MONOSPACE);t.setLetterSpacing(.09f);return t;
    }
    GradientDrawable shape(int fill,int stroke,int radius) {
        GradientDrawable g=new GradientDrawable();g.setColor(fill);g.setCornerRadius(dp(radius));
        if(stroke!=0)g.setStroke(dp(1),stroke);return g;
    }
    void style(Button b,boolean active,boolean light) {
        int fg=active?(light?PAPER:INK):(light?INK:PAPER);
        int bg=active?(light?INK:PAPER):(light?0xffe3e1d5:DARK);
        b.setBackgroundTintList(null);
        b.setBackground(new RippleDrawable(ColorStateList.valueOf(0x335c5d55),shape(bg,0,4),null));
        b.setTextColor(fg);b.setSelected(active);
    }
    Button btn(String title,boolean light,Runnable tap) {
        Button b=new Button(c);b.setText(title);b.setTextSize(15);b.setAllCaps(false);
        b.setMinHeight(dp(48));b.setMinimumHeight(dp(48));b.setMinWidth(dp(48));b.setMinimumWidth(dp(48));
        b.setGravity(Gravity.CENTER);b.setLetterSpacing(.01f);b.setStateListAnimator(null);
        style(b,false,light);pad(b,12,5);b.setOnClickListener(v->tap.run());return b;
    }
    View gap(int color){View v=new View(c);v.setBackgroundColor(color);v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);return v;}
    TextView label(String s,boolean paper){TextView t=mono(s,12,paper?SUB:SOFT);pad(t,0,5);return t;}
    void enabled(View v,boolean on){v.setEnabled(on);v.setAlpha(on?1f:.46f);}
    void titleBar(LinearLayout root,String section,String nav,Runnable back,boolean light) {
        LinearLayout top=line();pad(top,16,4);top.setBackgroundColor(light?PAPER:INK);
        if(back!=null){
            Button go=btn(nav,light,back);go.setContentDescription("返回"+nav);top.addView(go,p(WRAP,WRAP));
            top.addView(gap(0),p(12,1));
        }else{
            View register=gap(ACCENT);top.addView(register,p(6,15));top.addView(gap(0),p(9,1));
        }
        TextView brand=mono("PAPERGRADE",15,light?INK:PAPER);brand.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
        top.addView(brand,flex());
        TextView loc=mono(section,12,light?SUB:SOFT);top.addView(loc,p(WRAP,WRAP));
        root.addView(top,p(MATCH,WRAP));root.addView(gap(light?0xffc4c3b7:LINE),p(MATCH,1));
    }
    static final class CappedScroll extends ScrollView {
        final int limit;
        CappedScroll(Context c,int px){super(c);limit=px;setFillViewport(false);setVerticalScrollBarEnabled(false);}
        @Override protected void onMeasure(int w,int h){
            if(limit>0) {
                int mode=MeasureSpec.getMode(h),size=MeasureSpec.getSize(h);
                int max=mode==MeasureSpec.UNSPECIFIED?limit:Math.min(size,limit);
                h=MeasureSpec.makeMeasureSpec(max,MeasureSpec.AT_MOST);
            }
            super.onMeasure(w,h);
        }
    }
    static final class Shutter extends View {
        private final Paint pen=new Paint(Paint.ANTI_ALIAS_FLAG);
        Shutter(Context c,Runnable shoot) {
            super(c);setClickable(true);setFocusable(true);setContentDescription("快门，拍摄一张底片");
            setOnClickListener(v->shoot.run());setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        }
        @Override public CharSequence getAccessibilityClassName(){return Button.class.getName();}
        @Override protected void drawableStateChanged(){super.drawableStateChanged();invalidate();}
        @Override protected void onDraw(Canvas c) {
            float d=getResources().getDisplayMetrics().density;
            float radius=Math.min(Math.min(getWidth(),getHeight())/2f-3*d,34*d),x=getWidth()/2f,y=getHeight()/2f;
            pen.setStyle(Paint.Style.STROKE);pen.setStrokeWidth(isFocused()?3*d:1.6f*d);
            pen.setColor(isFocused()?ACCENT:SOFT);c.drawCircle(x,y,radius,pen);
            pen.setStyle(Paint.Style.FILL);pen.setColor(isPressed()?ACCENT:PAPER);c.drawCircle(x,y,radius-5*d,pen);
        }
    }
}
