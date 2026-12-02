package studio.papergrade.camera;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.DashPathEffect;
import android.graphics.Paint;
import android.graphics.Path;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import androidx.core.view.ViewCompat;
import static studio.papergrade.camera.StudioUi.*;

/** Two 32-step buckets on one scale. Native legend text is the accessible equivalent of the plot. */
final class ToneProofPanel extends LinearLayout {
    private final StudioUi ui;
    private final TextView scale,neutral,print,loading;
    private final LinearLayout chartGroup;
    private final TraceChart graph;
    private final Button compare;
    private TonalHistogram shown;

    ToneProofPanel(StudioUi ui,Runnable toggleReference,Runnable retry){
        super(ui.c);this.ui=ui;setOrientation(VERTICAL);
        setBackground(ui.shape(TONE_BASE,TONE_BORDER,4));ui.pad(this,10,7);
        chartGroup=ui.col();addView(chartGroup,ui.p(MATCH,WRAP));
        scale=ui.text("",12,SUB);chartGroup.addView(scale,ui.p(MATCH,WRAP));
        graph=new TraceChart(ui.c);
        chartGroup.addView(graph,ui.p(MATCH,78));
        LinearLayout axis=ui.line();
        TextView left=ui.mono("0",11,SUB),center=ui.mono("128",11,SUB),right=ui.mono("255",11,SUB);
        left.setGravity(Gravity.START);center.setGravity(Gravity.CENTER);right.setGravity(Gravity.END);
        axis.addView(left,ui.flex());axis.addView(center,ui.flex());axis.addView(right,ui.flex());
        axis.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        chartGroup.addView(axis,ui.p(MATCH,WRAP));
        neutral=legend();print=legend();
        chartGroup.addView(neutral,ui.p(MATCH,WRAP));chartGroup.addView(print,ui.p(MATCH,WRAP));
        loading=ui.text("正在计算阶调…",14,SUB);ui.pad(loading,0,8);
        loading.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);addView(loading,ui.p(MATCH,WRAP));
        compare=ui.btn("看底片参考",true,toggleReference);addView(compare,ui.p(MATCH,WRAP,4));
        Button again=ui.btn("重新计算阶调",true,retry);
        addView(again,ui.p(MATCH,WRAP,4));again.setVisibility(GONE);
        TextView note=ui.text("以屏幕校样取样。底片参考只做中性灰度，不代表传感器余量，也不用于保存。",12,SUB);
        ui.pad(note,0,5);addView(note,ui.p(MATCH,WRAP));
        presentRetry=again;
        show(null,false,false,false);
    }
    private final Button presentRetry;
    private TextView legend(){
        TextView label=ui.text("",13,INK);ui.pad(label,0,3);
        label.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        return label;
    }
    void show(TonalHistogram data,boolean reference,boolean busy,boolean error){
        boolean available=data!=null;
        chartGroup.setVisibility(available?VISIBLE:GONE);
        if(shown!=data){
            shown=data;graph.setHistogram(data);
            if(data!=null){
                scale.setText("每档取样占比   0–"+data.sharedCeilingPercent()+"%   ·   同尺度");
                scale.setContentDescription("纵轴：每档取样占比，0 到 "+data.sharedCeilingPercent()+"%；横轴：灰度，0 到 255；两条线用同一尺度。");
                fillLegend(neutral,"底片灰阶","虚线",data,true);
                fillLegend(print,"当前印相","实线",data,false);
            }else{
                neutral.setText("");neutral.setContentDescription(null);
                print.setText("");print.setContentDescription(null);
            }
        }
        loading.setVisibility(available?GONE:VISIBLE);
        String note=error?"未能显示阶调。可以关闭或重试。":"正在计算阶调…";
        if(!note.contentEquals(loading.getText()))loading.setText(note);
        presentRetry.setVisibility(error?VISIBLE:GONE);ui.enabled(presentRetry,!busy);
        compare.setVisibility(error && !reference?GONE:VISIBLE);
        String action=reference?"回当前印相":"看底片参考";
        if(!action.contentEquals(compare.getText()))compare.setText(action);
        compare.setSelected(reference);
        ViewCompat.setStateDescription(compare,reference?"正在查看底片参考":null);
        ui.enabled(compare,(available || reference) && !busy);
    }
    private static void fillLegend(TextView label,String name,String line,TonalHistogram h,boolean reference){
        String dark=h.percent(reference,0),light=h.percent(reference,31);
        label.setText(name+"（"+line+"）\n暗端 "+dark+"    亮端 "+light);
        label.setContentDescription(name+"，"+line+"。暗端 0 到 7，占 "+spoken(dark)+"；亮端 248 到 255，占 "+spoken(light)+"。");
    }
    private static String spoken(String percent){return percent.startsWith("<")?"不到 "+percent.substring(1):percent;}
    private static final class TraceChart extends View {
        private final Paint pen=new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Path line=new Path();
        private final DashPathEffect dots;
        private final float density;
        private TonalHistogram histogram;
        TraceChart(Context context){
            super(context);
            // Decorative: the same numbers are already printed by the scale, neutral
            // and print labels above. Without this TalkBack announces an unlabelled view.
            setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            density=context.getResources().getDisplayMetrics().density;
            dots=new DashPathEffect(new float[]{5*density,4*density},0);
        }
        void setHistogram(TonalHistogram value){histogram=value;invalidate();}
        @Override protected void onDraw(Canvas canvas){
            if(histogram==null)return;
            float left=density,right=getWidth()-density,top=3*density,bottom=getHeight()-2*density;
            if(right<=left || bottom<=top)return;
            pen.setStyle(Paint.Style.STROKE);pen.setStrokeWidth(density*.6f);pen.setPathEffect(null);pen.setColor(TONE_GUIDE);
            for(int n=0;n<=4;n++){
                float y=top+(bottom-top)*n/4;
                canvas.drawLine(left,y,right,y,pen);
            }
            for(int n=0;n<=4;n++){
                float x=left+(right-left)*n/4;
                canvas.drawLine(x,top,x,bottom,pen);
            }
            float peak=histogram.sharedCeilingPercent()*histogram.samples*.01f;
            step(canvas,false,left,right,top,bottom,peak);
            step(canvas,true,left,right,top,bottom,peak);
        }
        private void step(Canvas canvas,boolean reference,float left,float right,float top,float bottom,float peak){
            line.reset();
            for(int i=0;i<TonalHistogram.BINS;i++){
                float x=left+(right-left)*i/TonalHistogram.BINS;
                float y=bottom-(bottom-top)*histogram.at(reference,i)/peak;
                if(i==0)line.moveTo(x,y);else line.lineTo(x,y);
                line.lineTo(left+(right-left)*(i+1)/TonalHistogram.BINS,y);
            }
            pen.setColor(reference?TONE_TRACE:INK);
            // A pale underlay on dashed reference segments keeps the two encodings legible if the
            // distributions lie over one another. The solid trace remains in the gaps.
            if(reference){
                pen.setPathEffect(dots);pen.setColor(TONE_BASE);pen.setStrokeWidth(density*3.8f);
                canvas.drawPath(line,pen);pen.setColor(TONE_TRACE);
            }else pen.setPathEffect(null);
            pen.setStrokeWidth(density*(reference?1.7f:1.9f));canvas.drawPath(line,pen);
            pen.setPathEffect(null);
        }
    }
}
