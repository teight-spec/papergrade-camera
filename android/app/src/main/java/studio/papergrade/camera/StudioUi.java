package studio.papergrade.camera;

import android.animation.ValueAnimator;
import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.graphics.drawable.StateListDrawable;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.*;
import androidx.core.view.ViewCompat;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

/** Native controls, dynamic type and system accessibility. No rasterized UI text. */
final class StudioUi {
    static final int INK=0xff171816,DARK=0xff282a26,PAPER=0xffede9de,SOFT=0xffb9b9aa;
    static final int SUB=0xff5a5b50,LINE=0xff474940,ACCENT=0xffe68a6e,RED=0xff9d452e;
    static final int PAPER_SURFACE=0xffe3e1d5,PAPER_LINE=0xffc4c3b7,PAPER_CARD=0xffe1dfd3;
    static final int PAPER_STRIP=0xffdedcd1,PAPER_MAT=0xffd7d5ca,PAPER_WELL=0xffc9c7bd,PAPER_STRIP_WELL=0xffc7c6ba;
    static final int FINDER_BG=0xff101010,OVERLAY_BG=0xff1b1c19,MARK_LIGHT=0xfff6f6f6;
    static final int RECENT_PHOTO_BG=0xff232520,RECENT_EMPTY_BG=0xff292a27,RECENT_READY_BG=0xffbcb9aa,RECENT_READY_STROKE=0xffd9d5c7;
    static final int TONE_BASE=0xfff3f0e6,TONE_BORDER=0xffd3cfc0,TONE_GUIDE=0xffc2beb0,TONE_TRACE=0xff646153;
    static final int PROOF_DARK=0xff141713,PROOF_LIGHT=0xfffaf7e8;
    static final int RIPPLE=0x335c5d55,RIPPLE_SUBTLE=0x224c5048;
    static final int MATCH=ViewGroup.LayoutParams.MATCH_PARENT, WRAP=ViewGroup.LayoutParams.WRAP_CONTENT;
    private static final ThreadLocal<SimpleDateFormat> DATE_FORMAT=ThreadLocal.withInitial(
            ()->new SimpleDateFormat("yyyy.MM.dd  /  HH:mm",Locale.ROOT));
    final Context c;
    private final float density;
    StudioUi(Context c){this.c=c;this.density=c.getResources().getDisplayMetrics().density;}
    int dp(float v){return Math.round(v*density);}
    boolean reduceMotion(){return !ValueAnimator.areAnimatorsEnabled();}
    String date(long time){return DATE_FORMAT.get().format(new Date(time));}
    LinearLayout col(){LinearLayout v=new LinearLayout(c);v.setOrientation(LinearLayout.VERTICAL);return v;}
    LinearLayout line(){LinearLayout v=new LinearLayout(c);v.setOrientation(LinearLayout.HORIZONTAL);v.setGravity(Gravity.CENTER_VERTICAL);return v;}
    void pad(View v,int x,int y){v.setPadding(dp(x),dp(y),dp(x),dp(y));}
    LinearLayout.LayoutParams p(int w,int h){return new LinearLayout.LayoutParams(w<0?w:dp(w),h<0?h:dp(h));}
    LinearLayout.LayoutParams p(int w,int h,int topDp){
        LinearLayout.LayoutParams lp=p(w,h);lp.topMargin=dp(topDp);return lp;
    }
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
    Drawable focusableSurface(int fill,int stroke,int radius,boolean light,int rippleColor) {
        StateListDrawable states=new StateListDrawable();
        GradientDrawable focused=shape(fill,0,radius);
        focused.setStroke(dp(2),light?RED:ACCENT);
        states.addState(new int[]{android.R.attr.state_focused},focused);
        states.addState(new int[0],shape(fill,stroke,radius));
        if(rippleColor==0 || reduceMotion())return states;
        return new RippleDrawable(ColorStateList.valueOf(rippleColor),states,null);
    }
    Drawable focusOutline(boolean light,int radius) {
        StateListDrawable states=new StateListDrawable();
        GradientDrawable focused=shape(0,0,radius);
        focused.setStroke(dp(2),light?RED:ACCENT);
        states.addState(new int[]{android.R.attr.state_focused},focused);
        states.addState(new int[]{android.R.attr.state_selected},focused);
        states.addState(new int[0],shape(0,0,radius));
        return states;
    }
    void style(Button b,boolean active,boolean light) {
        int key=(active?1:0)|(light?2:0)|(reduceMotion()?4:0);
        if(Integer.valueOf(key).equals(b.getTag()))return;
        b.setTag(key);
        int fg=active?(light?PAPER:INK):(light?INK:PAPER);
        int bg=active?(light?INK:PAPER):(light?PAPER_SURFACE:DARK);
        b.setBackgroundTintList(null);
        b.setBackground(focusableSurface(bg,0,4,light,RIPPLE));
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
        titleBar(root,section,nav,back,light,null);
    }
    Button cameraBar(LinearLayout root,Runnable contact){
        return titleBar(root,"",null,null,false,contact);
    }
    private Button titleBar(LinearLayout root,String section,String nav,Runnable back,boolean light,Runnable contact) {
        LinearLayout top=line();pad(top,16,4);top.setBackgroundColor(light?PAPER:INK);
        if(back!=null){
            Button go=btn(nav,light,back);go.setContentDescription("返回"+nav);top.addView(go,p(WRAP,WRAP));
            top.addView(gap(0),p(12,1));
        }else{
            View register=gap(ACCENT);top.addView(register,p(6,15));top.addView(gap(0),p(9,1));
        }
        TextView brand=text("PAPERGRADE",15,light?INK:PAPER);
        brand.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
        brand.setLetterSpacing(.09f);
        top.addView(brand,flex());
        Button button=null;
        if(contact!=null){
            button=btn("印样",false,contact);button.setContentDescription("打开接触印样，查看本机底片");
            top.addView(button,p(WRAP,WRAP));
        }else{
            TextView loc=mono(section,12,light?SUB:SOFT);top.addView(loc,p(WRAP,WRAP));
        }
        root.addView(top,p(MATCH,WRAP));root.addView(gap(light?PAPER_LINE:LINE),p(MATCH,1));
        return button;
    }
    static final class RecentTile extends LinearLayout {
        private final StudioUi ui;
        private final FrameLayout window;
        private final ImageView photo;
        private final TextView caption;
        private Bitmap displayed;
        RecentTile(StudioUi ui,Runnable click){
            super(ui.c);this.ui=ui;
            setOrientation(VERTICAL);setGravity(Gravity.CENTER);setMinimumHeight(ui.dp(64));
            setPadding(ui.dp(2),ui.dp(1),ui.dp(2),ui.dp(1));
            setBackground(ui.focusableSurface(INK,0,4,false,RIPPLE_SUBTLE));
            setClickable(true);setFocusable(true);setOnClickListener(v->click.run());
            setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
            window=new FrameLayout(ui.c);
            window.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
            ui.pad(window,2,2);
            photo=new ImageView(ui.c);photo.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            photo.setBackgroundColor(RECENT_PHOTO_BG);photo.setScaleType(ImageView.ScaleType.FIT_CENTER);
            window.addView(photo,new FrameLayout.LayoutParams(MATCH,MATCH));addView(window,ui.p(45,34));
            TextView title=ui.text("回看",13,PAPER);title.setGravity(Gravity.CENTER);
            title.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);addView(title,ui.p(MATCH,WRAP));
            caption=ui.mono("\u00a0",10,SOFT);caption.setGravity(Gravity.CENTER);
            caption.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);addView(caption,ui.p(MATCH,WRAP));
        }
        @Override public CharSequence getAccessibilityClassName(){return Button.class.getName();}
        void bind(ExposureStore.Shot shot,Bitmap image,boolean issue,boolean resolved,boolean readError,boolean capturing){
            if(image!=displayed){
                displayed=image;
                if(image==null)photo.setImageDrawable(null);else photo.setImageBitmap(image);
            }
            if(window.getBackground()==null || Boolean.TRUE.equals(window.getTag())!=(image!=null)){
                window.setTag(image!=null);
                window.setBackground(ui.shape(image!=null?RECENT_READY_BG:RECENT_EMPTY_BG,image!=null?RECENT_READY_STROKE:LINE,2));
            }
            String mark=shot!=null?shot.shortId():resolved&&!readError?"暂无":"\u00a0";
            if(!mark.contentEquals(caption.getText()))caption.setText(mark);
            if(shot==null){
                setContentDescription(readError?"回看，暂未读到最近底片，仍可打开印样":
                        resolved?"回看，还没有底片":"回看，正在读取最近底片");
                ViewCompat.setStateDescription(this,null);
            }else{
                setContentDescription("回看最近底片 "+shot.shortId());
                ViewCompat.setStateDescription(this,issue?"无缩图，仍可打开":image==null?"正在准备缩图":null);
            }
            setEnabled(shot!=null && !capturing);setAlpha(isEnabled()?1f:.72f);
        }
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
        private final float density;
        Shutter(Context c,Runnable shoot) {
            super(c);density=c.getResources().getDisplayMetrics().density;
            setClickable(true);setFocusable(true);setContentDescription("快门，拍摄一张底片");
            setOnClickListener(v->shoot.run());setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        }
        @Override public CharSequence getAccessibilityClassName(){return Button.class.getName();}
        @Override protected void drawableStateChanged(){super.drawableStateChanged();invalidate();}
        @Override protected void onDraw(Canvas c) {
            float d=density;
            float radius=Math.min(Math.min(getWidth(),getHeight())/2f-3*d,34*d),x=getWidth()/2f,y=getHeight()/2f;
            pen.setStyle(Paint.Style.STROKE);pen.setStrokeWidth(isFocused()?3*d:1.6f*d);
            pen.setColor(isFocused()?ACCENT:SOFT);c.drawCircle(x,y,radius,pen);
            pen.setStyle(Paint.Style.FILL);pen.setColor(isPressed()?ACCENT:PAPER);c.drawCircle(x,y,radius-5*d,pen);
        }
    }
}
