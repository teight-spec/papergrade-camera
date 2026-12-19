package studio.papergrade.camera;

import android.Manifest;
import android.app.AlertDialog;
import android.content.*;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.*;
import android.provider.Settings;
import android.view.*;
import android.widget.*;
import androidx.activity.ComponentActivity;
import androidx.activity.OnBackPressedCallback;
import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.core.view.WindowInsetsControllerCompat;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicBoolean;
import static studio.papergrade.camera.StudioUi.*;

public final class CameraActivity extends ComponentActivity implements CameraRig.Events {
    private static final int CAMERA=0,SHEET=1,PRINT=2;
    // The private-store queue must survive a configuration change while a JPEG callback is pending.
    private static final ExecutorService DISK=Executors.newSingleThreadExecutor();
    private static final ExecutorService PUBLISH=Executors.newSingleThreadExecutor();
    // Main-thread listeners, held only for the lifetime of each Activity. Archive changes can
    // outlive the old shutter generation; they carry no view/readiness callback across it.
    private static final Set<CameraActivity> ARCHIVE_READERS=new LinkedHashSet<>();
    private final ExecutorService proofs=Executors.newSingleThreadExecutor();
    // One running strip job and at most its latest replacement; the full proof has its own queue.
    private final ThreadPoolExecutor stripWork=new ThreadPoolExecutor(1,1,0,TimeUnit.MILLISECONDS,new ArrayBlockingQueue<>(1));
    private final Random seeds=new Random();
    private final Handler main=new Handler(Looper.getMainLooper());
    private StudioUi ui;
    private LinearLayout page;
    private FrameLayout host,finderStage,overlay;
    private FinderSurface finder;
    private StudioUi.Shutter shutter;
    private TextView cameraStatus,evValue;
    private LinearLayout evGroup;private Button evMinus,evPlus;
    private Button contactButton,settingsButton;
    private StudioUi.RecentTile recentTile;
    private final RecentSlot<ExposureStore.Shot> recent=new RecentSlot<>(s->s.id);
    private Future<?> recentReadJob,recentThumbJob;
    private Bitmap recentThumb;
    private String thumbFor;
    private volatile int recentThumbGeneration;
    private boolean thumbFailed,archiveReady;
    private int openGeneration,printOrigin=SHEET;
    private final Button[] cameraPapers=new Button[4];
    private ExposureStore store;private PrintPublisher publisher;private CameraRig rig;
    private SharedPreferences prefs;private ActivityResultLauncher<String> permission;
    private OnBackPressedCallback inAppBack;
    private Recipe live,lab,proofed;
    private ExposureStore.Shot shot;
    private int screen=CAMERA,viewEpoch;
    private boolean resumed,capturing,reflowAfterCapture,exporting,deleting,front;
    private long stickyUntil;
    private ContactAdapter adapter;
    private Future<?> proofJob,toneJob;
    private volatile int proofEpoch,toneEpoch;
    private volatile String plateId;
    private volatile Darkroom.Plate plate;
    private ProofWindowImage image;
    private Bitmap developed;
    private Darkroom.Plate proofPlate;
    private Darkroom.TonePreview tonePreview;
    private ToneProofPanel tonePanel;
    private Button toneToggle;
    private TextView referenceBadge;
    private boolean tonesOpen,referenceShown,toneError,pairedProofPending;
    private final ImageView[] stripImages=new ImageView[4];
    private final LinearLayout[] stripCells=new LinearLayout[4];
    private final TextView[] stripTitles=new TextView[4];
    private TextView printStatus,printMeta,printRecipeSummary,toneHint;
    private Button publishButton,removeButton,filterButton,grainButton,viewPrint,recallButton;
    private Recipe.ShutterRecall recall;
    private Uri exported;
    private AtomicBoolean cancelExport;
    private CharSequence printMessage="";
    private boolean readFailed;
    private int stripRegion;
    private Button regionButton;
    private TextView stripNotice;
    private Darkroom.Plate stripSource;
    private StripLook stripWanted,stripReady;
    private Future<?> stripJob;
    private volatile int stripEpoch;
    private boolean stripError;
    private static final class StripLook {
        final Darkroom.Plate source;
        final String id;
        final int region,filter,grain,seed;
        StripLook(Darkroom.Plate source,String id,int region,Recipe r){
            this.source=source;this.id=id;this.region=region;filter=r.filter;grain=r.grain;seed=r.seed;
        }
        boolean agrees(Darkroom.Plate p,String uuid,int window,Recipe r){
            return source==p && id.equals(uuid) && region==window && filter==r.filter && grain==r.grain && seed==r.seed;
        }
    }

    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        ui=new StudioUi(this);store=new ExposureStore(this);publisher=new PrintPublisher(getApplicationContext());
        rig=new CameraRig(this,store,DISK,this);prefs=getSharedPreferences("camera",MODE_PRIVATE);
        live=new Recipe(prefs.getInt("paper",0),prefs.getInt("filter",0),prefs.getInt("grain",0),seeds.nextInt());
        permission=registerForActivityResult(new ActivityResultContracts.RequestPermission(),yes->{
            prefs.edit().putBoolean("blocked",!yes && !shouldShowRequestPermissionRationale(Manifest.permission.CAMERA)).apply();
            if(resumed && screen==CAMERA)startOrExplain();
        });
        host=new FrameLayout(this);host.setBackgroundColor(INK);
        configureInsets();setContentView(host);ViewCompat.requestApplyInsets(host);
        inAppBack=new OnBackPressedCallback(false){
            @Override public void handleOnBackPressed(){back();}
        };
        getOnBackPressedDispatcher().addCallback(this,inAppBack);
        ARCHIVE_READERS.add(this);
        DISK.execute(()->{
            boolean failure=false;
            try{store.init();}catch(IOException|RuntimeException ignored){failure=true;}
            final boolean error=failure;
            main.post(()->{
                if(!alive())return;
                archiveReady=!error;
                if(error && recent.needsRead())recent.deliver(recent.beginRead(),null,true);
                restoreRecent();refreshRecent();
            });
        });
        PUBLISH.execute(()->publisher.recover());
        if(saved!=null && saved.getInt("screen",CAMERA)!=CAMERA) {
            String id=saved.getString("shot");
            int origin=saved.getInt("printOrigin",SHEET)==CAMERA?CAMERA:SHEET;
            boolean reviewing=saved.getInt("screen")==PRINT && id!=null;
            sheet(); // Restore print without briefly opening the camera/sensor.
            if(reviewing)openById(id,SHEET,origin,false);
        }else camera();
    }
    private void configureInsets() {
        // API 36 enforces edge-to-edge. The window stays dark behind both system bars while
        // interactive content is inset from bars and side/notch cutouts on every OS we support.
        WindowCompat.enableEdgeToEdge(getWindow());
        WindowInsetsControllerCompat bars=WindowCompat.getInsetsController(getWindow(),host);
        bars.setAppearanceLightStatusBars(false);
        bars.setAppearanceLightNavigationBars(false);
        ViewCompat.setOnApplyWindowInsetsListener(host,(v,insets)->{
            Insets safe=insets.getInsets(WindowInsetsCompat.Type.systemBars()|WindowInsetsCompat.Type.displayCutout());
            v.setPadding(safe.left,safe.top,safe.right,safe.bottom);
            return insets;
        });
    }
    @Override protected void onResume(){
        super.onResume();resumed=true;
        if(screen==CAMERA){restoreRecent();startOrExplain();}
    }
    @Override protected void onPause(){
        resumed=false;capturing=false;rig.stop();updateBackRouting();
        if(screen==CAMERA){recent.stopRead();cancelRecentRead();cancelRecentThumb();}
        super.onPause();
    }
    @Override protected void onDestroy(){
        if(cancelExport!=null)cancelExport.set(true);
        if(adapter!=null)adapter.active=false;
        ARCHIVE_READERS.remove(this);cancelRecentRead();cancelRecentThumb();
        cancelProof();clearTone();clearStrips();developed=null;proofPlate=null;plate=null;
        rig.close();proofs.shutdownNow();stripWork.shutdownNow();super.onDestroy();
    }
    @Override protected void onSaveInstanceState(Bundle out){
        out.putInt("screen",screen);
        if(shot!=null)out.putString("shot",shot.id);
        if(screen==PRINT)out.putInt("printOrigin",printOrigin);
        super.onSaveInstanceState(out);
    }
    @Override public void onTrimMemory(int level) {
        super.onTrimMemory(level);
        if(level>=TRIM_MEMORY_UI_HIDDEN)ContactAdapter.evictAll();
    }
    @Override public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);ViewCompat.requestApplyInsets(host);
        if(screen==CAMERA && capturing){reflowAfterCapture=true;return;}
        if(screen==CAMERA)camera();else if(screen==SHEET)sheet();else if(shot!=null)print();
    }
    private boolean alive(){return !isFinishing() && !isDestroyed();}
    private boolean on(int epoch,int which){return alive() && viewEpoch==epoch && screen==which;}
    private boolean wide(){return getResources().getConfiguration().screenWidthDp>getResources().getConfiguration().screenHeightDp;}
    private void startPage(int which,boolean light) {
        viewEpoch++;openGeneration++;if(adapter!=null){adapter.active=false;adapter=null;}
        if(which!=CAMERA){recent.stopRead();cancelRecentRead();}
        cancelRecentThumb();recentTile=null;
        boolean keepReference=which==PRINT && tonesOpen && referenceShown;
        cancelProof();clearTone();clearStrips();referenceShown=keepReference;rig.stop();screen=which;updateBackRouting();
        if(image!=null){image.setImageDrawable(null);image=null;}
        developed=null;proofPlate=null;tonePanel=null;referenceBadge=null;regionButton=null;stripNotice=null;
        printRecipeSummary=null;toneHint=null;
        host.removeAllViews();
        if(which!=PRINT){
            tonesOpen=false;stripRegion=0;shot=null;recall=null;plate=null;plateId=null;proofed=null;exported=null;printMessage="";
        }
        host.setBackgroundColor(light?PAPER:INK);
        WindowInsetsControllerCompat bars=WindowCompat.getInsetsController(getWindow(),host);
        bars.setAppearanceLightStatusBars(light);
        bars.setAppearanceLightNavigationBars(light);
        page=ui.col();page.setBackgroundColor(light?PAPER:INK);
        host.addView(page,new FrameLayout.LayoutParams(MATCH,MATCH));
    }
    private void updateBackRouting() {
        // Let the system own predictive back-to-home on the camera root while idle.
        if(inAppBack!=null)inAppBack.setEnabled(screen!=CAMERA || capturing);
    }
    private void back() {
        if(screen==PRINT && exporting) {
            new AlertDialog.Builder(this).setTitle("取消这次保存？")
                    .setMessage("不会删除底片。还没有发布的成片将被丢弃。")
                    .setNegativeButton("继续保存",null).setPositiveButton("取消保存",(d,w)->{cancelExport.set(true);printMessage="正在取消…";refreshPrint();}).show();
        }else if(deleting || capturing){toast(capturing?"正在收好底片，请稍候。":"正在删除底片。");}
        else if(screen==PRINT)returnFromPrint();else if(screen==SHEET)camera();else finish();
    }
    private void camera() {
        startPage(CAMERA,false);
        contactButton=ui.cameraBar(page,()->{if(!capturing)sheet();});
        boolean horizontal=wide();
        LinearLayout body=new LinearLayout(this);
        body.setOrientation(horizontal?LinearLayout.HORIZONTAL:LinearLayout.VERTICAL);
        page.addView(body,ui.weight(false));
        finderStage=new FrameLayout(this);finderStage.setBackgroundColor(FINDER_BG);
        finder=new FinderSurface(this);finderStage.addView(finder,new FrameLayout.LayoutParams(MATCH,MATCH));
        overlay=new FrameLayout(this);finderStage.addView(overlay,new FrameLayout.LayoutParams(MATCH,MATCH));
        body.addView(finderStage,ui.weight(horizontal));
        int max=horizontal?0:ui.dp(getResources().getConfiguration().screenHeightDp*.46f);
        StudioUi.CappedScroll sc=new StudioUi.CappedScroll(this,max);sc.setBackgroundColor(INK);
        body.addView(sc,horizontal?ui.p(Math.max(220,Math.min(315,getResources().getConfiguration().screenWidthDp*42/100)),MATCH):ui.p(MATCH,WRAP));
        LinearLayout controls=ui.col();ui.pad(controls,12,5);sc.addView(controls);
        cameraStatus=ui.mono("纸阶  /  黑白取景",12,SOFT);cameraStatus.setGravity(Gravity.CENTER);
        cameraStatus.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        LinearLayout meter=ui.line();meter.addView(cameraStatus,ui.flex());
        evGroup=ui.line();evMinus=ui.btn("−",false,()->shift(-1));evPlus=ui.btn("+",false,()->shift(1));
        evValue=ui.mono("EV 0",12,PAPER);evValue.setGravity(Gravity.CENTER);ui.pad(evValue,4,0);
        evGroup.addView(evMinus,ui.p(48,WRAP));evGroup.addView(evValue,ui.p(WRAP,WRAP));evGroup.addView(evPlus,ui.p(48,WRAP));
        meter.addView(evGroup,ui.p(WRAP,WRAP));controls.addView(meter);
        HorizontalScrollView hs=new HorizontalScrollView(this);hs.setHorizontalScrollBarEnabled(false);hs.setFillViewport(true);
        LinearLayout papers=ui.line();papers.setGravity(Gravity.CENTER);hs.addView(papers);controls.addView(hs,ui.p(MATCH,WRAP,4));
        for(int i=0;i<4;i++) {
            final int n=i;Button b=ui.btn(Recipe.PAPERS[i],false,()->choose(0,n));cameraPapers[i]=b;
            b.setPadding(ui.dp(12),ui.dp(4),ui.dp(12),ui.dp(4));papers.addView(b,ui.p(WRAP,WRAP));
            if(i<3)papers.addView(ui.gap(0),ui.p(4,1));
        }
        LinearLayout bottom=ui.line();bottom.setGravity(Gravity.CENTER);
        recentTile=new StudioUi.RecentTile(ui,this::openRecent);
        bottom.addView(recentTile,ui.flex());
        shutter=new StudioUi.Shutter(this,this::take);bottom.addView(shutter,ui.p(86,84));
        settingsButton=ui.btn("配方",false,this::cameraOptions);settingsButton.setContentDescription("调整镜头滤镜和颗粒");
        bottom.addView(settingsButton,ui.flex());controls.addView(bottom,ui.p(MATCH,WRAP,4));
        restoreRecent();refreshRecent();updateCameraControls();
        if(resumed) startOrExplain();
    }
    private void startOrExplain() {
        if(!resumed || screen!=CAMERA)return;
        if(reflowAfterCapture){reflowAfterCapture=false;capturing=false;camera();return;}
        // Retry/resume starts a new session, not a continuation of an older shutter callback.
        capturing=false;stickyUntil=0;
        rig.stop();updateCameraControls();
        cameraStatus.setText("纸阶  /  黑白取景");
        if(checkSelfPermission(Manifest.permission.CAMERA)!=PackageManager.PERMISSION_GRANTED) {
            boolean blocked=prefs.getBoolean("blocked",false) && !shouldShowRequestPermissionRationale(Manifest.permission.CAMERA);
            overlay("打开取景器","只需相机权限。底片留在本机，成片由你决定是否保存到相册。",
                    blocked?"前往设置":"允许使用相机",()->{
                if(blocked) {
                    try {startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,Uri.parse("package:"+getPackageName())));}
                    catch(ActivityNotFoundException noSettings){toast("请到系统设置中允许纸阶使用相机。");}
                }else {
                    permission.launch(Manifest.permission.CAMERA);
                }
            });
            return;
        }
        if(prefs.getBoolean("blocked",false))prefs.edit().putBoolean("blocked",false).apply();
        overlay("正在打开镜头","等待第一帧黑白画面",null,null);
        rig.start(finder,live,wide());
    }
    private void overlay(String title,String reason,String action,Runnable tap) {
        finder.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        overlay.setVisibility(View.VISIBLE);overlay.removeAllViews();overlay.setBackgroundColor(OVERLAY_BG);overlay.setClickable(true);
        ScrollView scroll=new ScrollView(this);scroll.setFillViewport(true);
        LinearLayout card=ui.col();ui.pad(card,18,5);card.setGravity(Gravity.CENTER);
        TextView heading=ui.text(title,23,PAPER);heading.setGravity(Gravity.CENTER);card.addView(heading);
        TextView detail=ui.text(reason,15,SOFT);detail.setGravity(Gravity.CENTER);ui.pad(detail,6,6);card.addView(detail);
        if(action!=null){Button b=ui.btn(action,false,tap);ui.style(b,true,false);card.addView(b,ui.p(WRAP,WRAP,6));}
        scroll.addView(card);overlay.addView(scroll,new FrameLayout.LayoutParams(MATCH,MATCH));
    }
    @Override public void trouble(String text) {
        if(screen!=CAMERA || !alive() || !resumed)return;
        capturing=false;
        if(reflowAfterCapture){reflowAfterCapture=false;camera();return;}
        overlay("取景器已暂停",text,"重新打开",this::startOrExplain);
        cameraStatus.setText("黑白取景已暂停");updateCameraControls();
    }
    @Override public void finderStalled() {
        if(screen!=CAMERA || !alive() || !resumed)return;
        overlay("黑白画面暂时停住","正在等待新画面；恢复后才能拍摄。","重新打开",this::startOrExplain);
        if(!capturing && SystemClock.elapsedRealtime()>=stickyUntil)cameraStatus.setText("等待新的黑白画面");
        updateCameraControls();
    }
    @Override public void applied(boolean front) {
        if(screen!=CAMERA || !resumed || !alive())return;
        this.front=front;overlay.setVisibility(View.GONE);
        finder.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        updateCameraControls();showCurrentCameraLook();
    }
    private void showCurrentCameraLook(){
        if(!capturing && SystemClock.elapsedRealtime()>=stickyUntil && rig.ready())
            cameraStatus.setText((front?"前置 · 非镜像":"黑白取景")+"   /   "+Recipe.FILTERS[live.filter]+" · "+Recipe.GRAINS[live.grain]);
    }
    private void cameraMessage(String text){
        final long until=SystemClock.elapsedRealtime()+2600;
        stickyUntil=until;cameraStatus.setText(text);
        final int epoch=viewEpoch;
        main.postDelayed(()->{if(on(epoch,CAMERA) && resumed && stickyUntil==until)showCurrentCameraLook();},2700);
    }
    private void updateCameraControls() {
        updateBackRouting();
        if(shutter==null)return;
        boolean canUseFrame=rig.ready() && !capturing && resumed;
        ui.enabled(shutter,canUseFrame);ui.enabled(settingsButton,!capturing);ui.enabled(contactButton,!capturing);
        refreshRecent();
        CameraRig.Bias bias=rig.bias();
        evGroup.setVisibility(bias==null?View.GONE:View.VISIBLE);
        if(bias!=null){
            boolean changing=rig.changingExposure();
            String evText=changing?"EV …":"EV "+bias.value();
            evValue.setText(evText);
            evValue.setContentDescription(changing?"正在调整曝光":"当前曝光补偿 "+evText);
            String evSpoken=changing?"正在调整曝光":evText;
            evMinus.setContentDescription("降低曝光补偿，目前 "+evSpoken);evPlus.setContentDescription("提高曝光补偿，目前 "+evSpoken);
            ui.enabled(evMinus,canUseFrame && bias.index>bias.low);ui.enabled(evPlus,canUseFrame && bias.index<bias.high);
        }
        for(int i=0;i<4;i++){
            Button b=cameraPapers[i];ui.style(b,i==live.paper,false);ui.enabled(b,!capturing);
            b.setContentDescription("相纸 "+Recipe.PAPERS[i]+(i==live.paper?"，已选":"")+"。"+Recipe.PAPER_NOTES[i]);
        }
    }
    private void shift(int direction){
        if(!capturing && rig.ready()){rig.shift(direction);updateCameraControls();}
    }
    @Override public void exposureResult(boolean ok){
        if(!alive() || screen!=CAMERA)return;
        if(!ok)cameraMessage("未能调整，已恢复之前的曝光。");
        updateCameraControls();
    }
    private void cameraOptions(){
        if(capturing)return;
        LinearLayout panel=ui.col();panel.setBackgroundColor(PAPER);ui.pad(panel,16,12);
        panel.addView(ui.text("镜头滤镜 · 改变颜色的明暗",13,SUB),ui.p(MATCH,WRAP));
        panel.addView(buildCameraRecipeRow(1,Recipe.FILTERS),ui.p(MATCH,WRAP,6));
        panel.addView(ui.text("颗粒 · 改变相纸的表面",13,SUB),ui.p(MATCH,WRAP,12));
        panel.addView(buildCameraRecipeRow(2,Recipe.GRAINS),ui.p(MATCH,WRAP,6));
        new AlertDialog.Builder(this).setTitle("拍摄配方").setView(panel).setPositiveButton("完成",null).show();
    }
    private HorizontalScrollView buildCameraRecipeRow(int kind,String[] names){
        HorizontalScrollView scroll=new HorizontalScrollView(this);
        scroll.setHorizontalScrollBarEnabled(false);scroll.setFillViewport(true);
        LinearLayout row=ui.line();scroll.addView(row);
        final Button[] buttons=new Button[names.length];
        for(int i=0;i<names.length;i++){
            final int index=i;
            Button b=ui.btn(names[i],true,()->{
                choose(kind,index);
                for(int k=0;k<buttons.length;k++)ui.style(buttons[k],live.at(kind)==k,true);
            });
            ui.style(b,live.at(kind)==i,true);
            buttons[i]=b;
            row.addView(b,ui.flex());
            if(i<names.length-1)row.addView(ui.gap(0),ui.p(4,1));
        }
        return scroll;
    }
    private void pick(int kind) {
        if(exporting || deleting || capturing)return;
        Recipe r=screen==PRINT?lab:live;
        String[] names=kind==1?Recipe.FILTERS:Recipe.GRAINS;
        new AlertDialog.Builder(this).setTitle(kind==1?"镜头滤镜 · 改变颜色的明暗":"颗粒 · 改变相纸的表面")
                .setSingleChoiceItems(names,r.at(kind),(d,w)->{d.dismiss();choose(kind,w);})
                .setNegativeButton("取消",null).show();
    }
    private void choose(int kind,int index) {
        if(screen==CAMERA && !capturing && live.at(kind)!=index){
            live=live.change(kind,index);
            prefs.edit().putInt("paper",live.paper).putInt("filter",live.filter).putInt("grain",live.grain).apply();
            rig.setRecipe(live);updateCameraControls();
        } else if(screen==PRINT && !exporting && !deleting && lab.at(kind)!=index){
            recall.edited();applyPrintRecipe(lab.change(kind,index));
        }
    }
    private void applyPrintRecipe(Recipe selection) {
        lab=selection;exported=null;printMessage="";
        final ExposureStore.Shot s=shot;
        DISK.execute(()->{try{store.remember(s,selection);}catch(IOException e){
            main.post(()->{if(alive() && screen==PRINT && shot==s && lab==selection)toast("此配方未能记录，底片没有改变。");});
        }});
        renderProof();
    }
    private void recallShutter(){
        if(screen!=PRINT || recall==null || deleting || exporting || referenceShown)return;
        Recipe next=recall.take(lab);
        if(next!=null)applyPrintRecipe(next);
    }
    private void take() {
        if(capturing || screen!=CAMERA || !resumed)return;
        if(!rig.ready()){rig.refreshPreview();updateCameraControls();return;}
        long tappedAt=System.currentTimeMillis();
        openGeneration++; // A new shutter tap takes precedence over an old async review request.
        capturing=true;rig.take(tappedAt);
        if(!capturing)return; // A lease may expire exactly between the enabled control and tap.
        shutter.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY);
        cameraStatus.setText("正在收好底片…");updateCameraControls();
    }
    @Override public void shutterResult(ExposureStore.Shot completed,String error) {
        capturing=false;
        if(!alive() || screen!=CAMERA)return;
        if(reflowAfterCapture){reflowAfterCapture=false;camera();}
        if(error!=null){cameraMessage(error);toast(error);updateCameraControls();return;}
        cameraMessage("已收好底片 "+completed.shortId());
        live=live.reseed(seeds.nextInt());rig.setRecipe(live);updateCameraControls();
    }
    private void sheet() {
        startPage(SHEET,true);
        ui.titleBar(page,"底片","相机",this::back,true);
        LinearLayout mast=ui.col();ui.pad(mast,17,9);
        TextView title=ui.text("接触印样",29,INK);mast.addView(title);
        TextView count=ui.mono("本机底片  /  正在读取",13,SUB);
        count.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        mast.addView(count);page.addView(mast);
        FrameLayout area=new FrameLayout(this);page.addView(area,ui.weight(false));final int epoch=viewEpoch;
        DISK.execute(()->{
            try {
                List<ExposureStore.Shot> list=store.list();
                main.post(()->populateSheetArea(area,count,list,epoch));
            } catch(IOException error){
                main.post(()->showSheetReadError(area,count,epoch));
            }
        });
    }
    private void populateSheetArea(FrameLayout area,TextView count,List<ExposureStore.Shot> list,int epoch){
        if(!on(epoch,SHEET))return;
        count.setText("本机底片  /  "+list.size()+" 张");
        if(list.isEmpty()){
            sheetCard(area,"还没有底片","拍下一张，它就会出现在这里。原片只留在这台设备。","去拍摄",this::camera);
            return;
        }
        int width=getResources().getConfiguration().screenWidthDp;
        int columns=Math.max(1,Math.min(5,width/(getResources().getConfiguration().fontScale>1.4f?200:152)));
        int tile=Math.max(100,Math.min(220,(width-32-(columns-1)*9)/columns));
        GridView grid=new GridView(this);ui.pad(grid,12,5);grid.setNumColumns(columns);
        grid.setHorizontalSpacing(ui.dp(8));grid.setVerticalSpacing(ui.dp(10));grid.setStretchMode(GridView.STRETCH_COLUMN_WIDTH);
        grid.setClipToPadding(false);grid.setVerticalScrollBarEnabled(true);
        grid.setDrawSelectorOnTop(true);grid.setSelector(ui.focusOutline(true,3));
        adapter=new ContactAdapter(ui,store,proofs,list,tile);
        grid.setAdapter(adapter);grid.setOnItemClickListener((p,v,pos,id)->openById(list.get(pos).id,SHEET,false));
        area.addView(grid,new FrameLayout.LayoutParams(MATCH,MATCH));
    }
    private void showSheetReadError(FrameLayout area,TextView count,int epoch){
        if(!on(epoch,SHEET))return;
        count.setText("本机底片  /  读取失败");
        sheetCard(area,"没有读到印样","未能打开本地底片夹。请确认设备有可用空间。","重新读取",this::sheet);
    }
    private void sheetCard(FrameLayout area,String title,String text,String action,Runnable tap){
        ScrollView scroll=new ScrollView(this);scroll.setFillViewport(true);
        LinearLayout card=ui.col();card.setGravity(Gravity.CENTER);ui.pad(card,24,10);
        TextView t=ui.text(title,24,INK);t.setGravity(Gravity.CENTER);card.addView(t);
        TextView desc=ui.text(text,16,SUB);desc.setGravity(Gravity.CENTER);ui.pad(desc,0,10);card.addView(desc);
        Button act=ui.btn(action,true,tap);card.addView(act,ui.p(WRAP,WRAP));scroll.addView(card);
        area.addView(scroll,new FrameLayout.LayoutParams(MATCH,MATCH));
    }
    private void cancelRecentRead(){
        if(recentReadJob!=null){recentReadJob.cancel(true);recentReadJob=null;}
    }
    private void cancelRecentThumb(){
        recentThumbGeneration++;
        if(recentThumbJob!=null){recentThumbJob.cancel(true);recentThumbJob=null;}
        recentThumb=null;thumbFor=null;thumbFailed=false;
    }
    private void restoreRecent(){
        if(!resumed || !archiveReady || screen!=CAMERA || !recent.needsRead())return;
        long ticket=recent.beginRead();
        // One cancellable read-only streaming pass after archive recovery. No shutter work waits
        // behind this enumeration, or behind thumbnail rendering on the proof executor.
        recentReadJob=proofs.submit(()->{
            ExposureStore.Shot candidate=null;boolean bad=false;
            try{candidate=store.latestCommitted(()->false);}
            catch(InterruptedIOException cancelled){return;}
            catch(IOException|RuntimeException unreadable){bad=true;}
            ExposureStore.Shot found=candidate;boolean error=bad;
            main.post(()->{
                if(!alive() || !recent.deliver(ticket,found,error))return;
                recentReadJob=null;refreshRecent();
            });
        });
    }
    private void refreshRecent(){
        if(screen!=CAMERA || recentTile==null || !alive())return;
        ExposureStore.Shot candidate=recent.latest();
        if(candidate==null){
            recentTile.bind(null,null,false,recent.resolved(),recent.failed(),capturing);return;
        }
        if(resumed && !candidate.id.equals(thumbFor)){
            cancelRecentThumb();thumbFor=candidate.id;
            final int request=recentThumbGeneration,view=viewEpoch;
            final long revision=recent.revision();
            recentThumbJob=proofs.submit(()->{
                Bitmap rendered=null;
                try{rendered=store.recentThumbnail(candidate,()->recentThumbGeneration!=request);}
                catch(InterruptedIOException cancelled){return;}
                catch(IOException|RuntimeException|OutOfMemoryError ignored){/* The ID stays usable. */}
                Bitmap image=rendered;
                main.post(()->{
                    if(!on(view,CAMERA) || request!=recentThumbGeneration || !recent.matches(revision,candidate.id)){
                        if(image!=null)image.recycle();return;
                    }
                    recentThumbJob=null;recentThumb=image;thumbFailed=image==null;refreshRecent();
                });
            });
        }
        recentTile.bind(candidate,recentThumb,thumbFailed,true,false,capturing);
    }
    @Override public void archived(ExposureStore.Shot completed){
        for(CameraActivity listener:new ArrayList<>(ARCHIVE_READERS)){
            if(!listener.alive())continue;
            listener.cancelRecentRead();
            listener.recent.committed(completed);
            listener.cancelRecentThumb();listener.refreshRecent();
        }
    }
    private void archiveRemoved(String id){
        for(CameraActivity listener:new ArrayList<>(ARCHIVE_READERS)){
            if(!listener.alive() || !listener.recent.removed(id))continue;
            listener.cancelRecentRead();listener.cancelRecentThumb();
            listener.restoreRecent();listener.refreshRecent();
        }
    }
    private void openRecent(){
        ExposureStore.Shot latest=recent.latest();
        if(!capturing && screen==CAMERA && latest!=null)openById(latest.id,CAMERA,true);
    }
    private void returnFromPrint(){if(printOrigin==CAMERA)camera();else sheet();}
    private void openById(String id,int origin,boolean onlyRecent){openById(id,origin,origin,onlyRecent);}
    private void openById(String id,int scope,int origin,boolean onlyRecent){
        final int epoch=viewEpoch,request=++openGeneration;
        final long revision=recent.revision();
        DISK.execute(()->{
            try{
                ExposureStore.Shot found=store.read(id);
                Recipe previous=store.printRecipe(found);
                main.post(()->deliverOpenedShot(found,previous,epoch,scope,origin,request,onlyRecent,revision,id));
            }catch(IOException missing){
                main.post(()->deliverMissingShot(epoch,scope,request,onlyRecent,revision,id));
            }
        });
    }
    private void deliverOpenedShot(ExposureStore.Shot found,Recipe previous,int epoch,int scope,int origin,
                                   int request,boolean onlyRecent,long revision,String id){
        if(!on(epoch,scope) || request!=openGeneration || capturing || (onlyRecent && !recent.matches(revision,id)))return;
        shot=found;lab=previous;recall=new Recipe.ShutterRecall(found.captureKnown?found.recipe:null);
        printOrigin=origin;exported=null;printMessage="";readFailed=false;
        print();
    }
    private void deliverMissingShot(int epoch,int scope,int request,boolean onlyRecent,long revision,String id){
        if(!on(epoch,scope) || request!=openGeneration || (onlyRecent && !recent.matches(revision,id)))return;
        if(onlyRecent)archiveRemoved(id);
        toast("这张底片已不在本机。");
    }
    private String printIdentity(ExposureStore.Shot s){return "底片 "+s.shortId()+"\n"+ui.date(s.time);}
    private void print() {
        startPage(PRINT,true);
        ui.titleBar(page,"印放台",printOrigin==CAMERA?"相机":"印样",this::back,true);
        boolean horizontal=wide();
        LinearLayout body=new LinearLayout(this);body.setOrientation(horizontal?LinearLayout.HORIZONTAL:LinearLayout.VERTICAL);
        page.addView(body,ui.weight(false));
        FrameLayout mat=new FrameLayout(this);ui.pad(mat,12,9);mat.setBackgroundColor(PAPER_MAT);
        image=new ProofWindowImage(this);image.setContentDescription("这张底片的黑白印放预览");
        mat.addView(image,new FrameLayout.LayoutParams(MATCH,MATCH));
        referenceBadge=ui.text("底片灰阶参考",12,PAPER);ui.pad(referenceBadge,8,3);
        referenceBadge.setBackground(ui.shape(INK,0,2));
        referenceBadge.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        FrameLayout.LayoutParams badge=new FrameLayout.LayoutParams(WRAP,WRAP,Gravity.TOP|Gravity.START);
        badge.setMargins(ui.dp(5),ui.dp(4),ui.dp(5),0);
        mat.addView(referenceBadge,badge);referenceBadge.setVisibility(View.GONE);
        body.addView(mat,ui.weight(horizontal));
        int limit=horizontal?0:ui.dp(getResources().getConfiguration().screenHeightDp*.50f);
        StudioUi.CappedScroll scroll=new StudioUi.CappedScroll(this,limit);
        body.addView(scroll,horizontal?ui.p(Math.max(255,Math.min(350,getResources().getConfiguration().screenWidthDp*44/100)),MATCH):ui.p(MATCH,WRAP));
        LinearLayout tools=ui.col();ui.pad(tools,12,6);scroll.addView(tools);
        LinearLayout meta=ui.line();printMeta=ui.mono(printIdentity(shot),12,SUB);meta.addView(printMeta,ui.flex());
        toneToggle=ui.btn("阶调",true,this::toggleTones);meta.addView(toneToggle,ui.p(WRAP,WRAP));
        tools.addView(meta,ui.p(MATCH,WRAP));
        printRecipeSummary=ui.text("",12,SUB);
        tools.addView(printRecipeSummary,ui.p(MATCH,WRAP,3));
        toneHint=ui.text("展开阶调可对比底片灰阶与成片明暗分布",12,SUB);
        tools.addView(toneHint,ui.p(MATCH,WRAP,2));
        tonePanel=new ToneProofPanel(ui,this::toggleReference,this::retryTones);
        tools.addView(tonePanel,ui.p(MATCH,WRAP,6));
        LinearLayout stripHeading=ui.line();
        stripHeading.addView(ui.label("相纸试条",true),ui.flex());
        regionButton=ui.btn("试条位置 · 整张",true,this::pickStripRegion);
        stripHeading.addView(regionButton,ui.p(WRAP,WRAP));tools.addView(stripHeading,ui.p(MATCH,WRAP,6));
        HorizontalScrollView hs=new HorizontalScrollView(this);hs.setHorizontalScrollBarEnabled(false);hs.setFillViewport(true);
        LinearLayout strips=ui.line();strips.setGravity(Gravity.CENTER);hs.addView(strips);tools.addView(hs,ui.p(MATCH,WRAP,4));
        float type=getResources().getConfiguration().fontScale;
        int stripW=Math.max(69,Math.min(122,Math.round(69*Math.max(1,type))));
        for(int i=0;i<4;i++) {
            final int n=i;
            LinearLayout cell=new LinearLayout(this){
                @Override public CharSequence getAccessibilityClassName(){return Button.class.getName();}
            };
            cell.setOrientation(LinearLayout.VERTICAL);ui.pad(cell,3,3);cell.setGravity(Gravity.CENTER);
            cell.setMinimumHeight(ui.dp(48));cell.setMinimumWidth(ui.dp(48));cell.setFocusable(true);
            cell.setOnClickListener(v->choose(0,n));cell.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
            ImageView small=new ImageView(this);small.setScaleType(ImageView.ScaleType.FIT_CENTER);small.setBackgroundColor(PAPER_STRIP_WELL);
            small.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);cell.addView(small,ui.p(MATCH,48));
            TextView name=ui.text(Recipe.PAPERS[n],14,INK);name.setGravity(Gravity.CENTER);name.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);cell.addView(name);
            strips.addView(cell,ui.p(stripW,WRAP));if(i<3)strips.addView(ui.gap(0),ui.p(4,1));
            stripCells[i]=cell;stripImages[i]=small;stripTitles[i]=name;
        }
        stripNotice=ui.text("",12,SUB);stripNotice.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        stripNotice.setVisibility(View.GONE);tools.addView(stripNotice,ui.p(MATCH,WRAP,4));
        LinearLayout settings=ui.line();filterButton=ui.btn("",true,()->pick(1));grainButton=ui.btn("",true,()->pick(2));
        settings.addView(filterButton,ui.flex());settings.addView(ui.gap(0),ui.p(6,1));settings.addView(grainButton,ui.flex());tools.addView(settings,ui.p(MATCH,WRAP,6));
        recallButton=ui.btn("还原拍摄配方",true,this::recallShutter);
        tools.addView(recallButton,ui.p(WRAP,WRAP,6));
        printStatus=ui.text("",14,SUB);printStatus.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);ui.pad(printStatus,2,4);tools.addView(printStatus,ui.p(MATCH,WRAP,4));
        LinearLayout act=ui.line();publishButton=ui.btn("保存成片",true,()->{if(readFailed)renderProof();else publish();});ui.style(publishButton,true,true);
        removeButton=ui.btn("删除底片",true,this::confirmRemove);
        act.addView(publishButton,ui.flex());act.addView(ui.gap(0),ui.p(6,1));act.addView(removeButton,ui.p(WRAP,WRAP));tools.addView(act,ui.p(MATCH,WRAP,4));
        viewPrint=ui.btn("查看已保存的成片",true,()->{
            if(exported==null)return;
            try {startActivity(new Intent(Intent.ACTION_VIEW).setDataAndType(exported,"image/png").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION));}
            catch(ActivityNotFoundException missing){toast("可在系统相册的 Papergrade 文件夹查看。");}
        });tools.addView(viewPrint,ui.p(MATCH,WRAP,6));
        renderProof();
    }
    private void cancelProof() {
        proofEpoch++;
        if(proofJob!=null){proofJob.cancel(true);proofJob=null;}
        pairedProofPending=false;
    }
    private void clearTone(){
        toneEpoch++;
        if(toneJob!=null){toneJob.cancel(true);toneJob=null;}
        tonePreview=null;referenceShown=false;toneError=false;
        if(tonePanel!=null)tonePanel.show(null,false,false,false);
    }
    private void toggleTones(){
        if(screen!=PRINT || exporting || deleting)return;
        tonesOpen=!tonesOpen;
        if(!tonesOpen){
            boolean cancelPaired=pairedProofPending;
            clearTone();showProofImage();
            if(cancelPaired){renderProof();return;}
        }
        refreshPrint();
        if(tonesOpen)requestTones();
    }
    private void toggleReference(){
        if(!tonesOpen || exporting || deleting)return;
        if(!referenceShown && (tonePreview==null || proofed!=lab))return;
        // Leaving reference remains possible even while regenerating or after a read error.
        referenceShown=!referenceShown;showProofImage();refreshPrint();
    }
    private void showProofImage(){
        if(image==null)return;
        if(!referenceShown){
            if(developed==null){
                image.setImageDrawable(null);
                image.setContentDescription(readFailed?"未能读取这张底片，原文件没有改动。":"正在显影黑白印放预览");
            }else{
                image.setImageBitmap(developed);
                image.setContentDescription("这张底片的黑白印放预览");
            }
            if(referenceBadge!=null)referenceBadge.setVisibility(View.GONE);
            return;
        }
        boolean ready=tonePreview!=null;
        String shortLabel=ready?"底片灰阶参考":toneError||readFailed?"暂时无法显示底片参考":"正在准备底片参考";
        if(ready)image.setImageBitmap(tonePreview.reference);else image.setImageDrawable(null);
        image.setContentDescription(ready?"这张底片的中性灰阶参考，未应用相纸、滤镜或颗粒。":shortLabel);
        if(referenceBadge!=null){referenceBadge.setText(shortLabel);referenceBadge.setVisibility(View.VISIBLE);}
    }
    private void retryTones(){
        if(readFailed){renderProof();return;}
        toneError=false;showProofImage();refreshPrint();requestTones();
    }
    private void requestTones(){
        if(!tonesOpen || toneJob!=null || tonePreview!=null || toneError || drawingPrint())return;
        final int mark=toneEpoch,view=viewEpoch,revision=proofEpoch;
        final Darkroom.Plate source=proofPlate;final Bitmap shown=developed;
        final Recipe r=lab;final ExposureStore.Shot s=shot;
        toneJob=proofs.submit(()->{
            try{
                Darkroom.TonePreview pair=source.compare(shown,()->toneEpoch!=mark || proofEpoch!=revision);
                main.post(()->deliverToneSuccess(pair,view,mark,revision,s,r,shown));
            }catch(InterruptedIOException cancelled){/* Folded, replaced or navigated away. */}
            catch(Exception|OutOfMemoryError e){
                main.post(()->deliverToneFailure(view,mark,revision));
            }
        });
    }
    private void deliverToneSuccess(Darkroom.TonePreview pair,int view,int mark,int revision,
                                    ExposureStore.Shot s,Recipe r,Bitmap shown){
        if(!on(view,PRINT) || !tonesOpen || toneEpoch!=mark || proofEpoch!=revision
                || shot!=s || lab!=r || shown!=developed){
            pair.reference.recycle();return;
        }
        toneJob=null;tonePreview=pair;
        if(referenceShown)showProofImage();
        refreshPrint();
    }
    private void deliverToneFailure(int view,int mark,int revision){
        if(!on(view,PRINT) || !tonesOpen || toneEpoch!=mark || proofEpoch!=revision)return;
        toneJob=null;toneError=true;
        if(referenceShown)showProofImage();
        refreshPrint();
    }
    private void pickStripRegion(){
        if(screen!=PRINT || exporting || deleting)return;
        int view=viewEpoch;ExposureStore.Shot owner=shot;
        new AlertDialog.Builder(this).setTitle("试条位置")
                .setSingleChoiceItems(StripWindow.LABELS,stripRegion,(dialog,which)->{
                    dialog.dismiss();
                    if(!on(view,PRINT) || owner!=shot || exporting || deleting)return;
                    if(stripRegion==which && !stripError)return;
                    stripRegion=which;resetStripWork();
                    updateStripControls();requestStrips();
                }).setNegativeButton("取消",null).show();
    }
    private void resetStripWork(){
        stripEpoch++;
        if(stripJob!=null){stripJob.cancel(true);stripJob=null;stripWork.purge();}
        stripWanted=null;stripReady=null;stripError=false;
        for(ImageView card:stripImages)if(card!=null)card.setImageDrawable(null);
        if(image!=null)image.showWindow(null,0,0,0);
    }
    private void clearStrips(){resetStripWork();stripSource=null;}
    private void updateStripControls(){
        if(regionButton==null)return;
        String place=StripWindow.LABELS[stripRegion],title="试条位置 · "+place;
        if(!title.contentEquals(regionButton.getText()))regionButton.setText(title);
        regionButton.setContentDescription("试条位置："+place+"。只影响四张试条，整幅印相不会裁切。");
        ui.enabled(regionButton,!exporting && !deleting && !readFailed);
        String note=stripError?"暂时没有试条；可重选位置。整幅印相不受影响。":
                stripReady==null && !readFailed?"正在制作"+place+"试条…":"";
        if(!note.contentEquals(stripNotice.getText()))stripNotice.setText(note);
        stripNotice.setVisibility(note.isEmpty()?View.GONE:View.VISIBLE);
    }
    private void requestStrips(){
        if(screen!=PRINT || stripSource==null || shot==null || deleting || readFailed)return;
        if(stripWanted!=null && stripWanted.agrees(stripSource,shot.id,stripRegion,lab))return;
        resetStripWork();
        final StripLook wanted=new StripLook(stripSource,shot.id,stripRegion,lab);
        final Recipe look=lab;
        final int epoch=stripEpoch,view=viewEpoch;
        stripWanted=wanted;updateStripControls();
        stripJob=stripWork.submit(()->{
            try{
                Darkroom.StripProofs result=wanted.source.strips(wanted.region,look,()->stripEpoch!=epoch);
                main.post(()->deliverStripSuccess(result,wanted,view,epoch));
            }catch(InterruptedIOException cancelled){/* A newer exact window owns the slot. */}
            catch(Exception|OutOfMemoryError error){
                main.post(()->deliverStripFailure(wanted,view,epoch));
            }
        });
    }
    private void deliverStripSuccess(Darkroom.StripProofs result,StripLook wanted,int view,int epoch){
        if(!on(view,PRINT) || stripEpoch!=epoch || stripWanted!=wanted || shot==null
                || !wanted.agrees(stripSource,shot.id,stripRegion,lab)){
            result.recycle();return;
        }
        stripJob=null;stripReady=wanted;
        for(int n=0;n<stripImages.length;n++)stripImages[n].setImageBitmap(result.cards[n]);
        image.showWindow(wanted.region==0?null:result.window,wanted.source.full.w,wanted.source.full.h,wanted.region);
        updateStripControls();
    }
    private void deliverStripFailure(StripLook wanted,int view,int epoch){
        if(!on(view,PRINT) || stripEpoch!=epoch || stripWanted!=wanted)return;
        stripJob=null;stripError=true;updateStripControls();
    }
    private boolean drawingPrint(){return deleting || proofed!=lab || developed==null || proofPlate==null;}
    private static final class DevelopedProof {
        final Darkroom.Plate plate;
        final Darkroom.Proof proof;
        final boolean tonalIssue;
        DevelopedProof(Darkroom.Plate plate,Darkroom.Proof proof,boolean tonalIssue){
            this.plate=plate;this.proof=proof;this.tonalIssue=tonalIssue;
        }
    }
    private Darkroom.Plate ensurePlateForShot(ExposureStore.Shot s,Darkroom.Cancel stop) throws IOException {
        Darkroom.Plate cached=plate;
        if(cached!=null && s.id.equals(plateId))return cached;
        Darkroom.Plate loaded=new Darkroom.Source(s.negative()).plate(1440,stop);
        Darkroom.check(stop);
        plate=loaded;plateId=s.id;
        return loaded;
    }
    private DevelopedProof developProofWithFallback(ExposureStore.Shot s,Recipe r,boolean searchTones,Darkroom.Cancel stop)
            throws IOException {
        Darkroom.Plate p=ensurePlateForShot(s,stop);
        if(!searchTones)return new DevelopedProof(p,p.proof(1280,r,false,stop),false);
        try{
            return new DevelopedProof(p,p.proof(1280,r,true,stop),false);
        }catch(OutOfMemoryError optionalTooLarge){
            // The optional reference must not take the ordinary print offline.
            return new DevelopedProof(p,p.proof(1280,r,false,stop),true);
        }
    }
    private void deliverProofSuccess(DevelopedProof outcome,int view,int epoch,int toneRevision,
                                     ExposureStore.Shot s,Recipe r){
        Darkroom.Proof made=outcome.proof;
        if(!on(view,PRINT) || proofEpoch!=epoch || shot!=s || lab!=r){
            made.print.recycle();
            if(made.tone!=null)made.tone.reference.recycle();
            return;
        }
        proofJob=null;pairedProofPending=false;developed=made.print;proofPlate=outcome.plate;
        if(made.tone!=null){
            if(tonesOpen && toneEpoch==toneRevision)tonePreview=made.tone;
            else made.tone.reference.recycle();
        }
        toneError=outcome.tonalIssue;showProofImage();
        stripSource=outcome.plate;
        printMeta.setText(printIdentity(s)+"   /   "+outcome.plate.full.w+" × "+outcome.plate.full.h);
        proofed=r;refreshPrint();requestTones();requestStrips();
    }
    private void deliverProofFailure(int view,int epoch){
        if(!on(view,PRINT) || proofEpoch!=epoch)return;
        proofJob=null;pairedProofPending=false;readFailed=true;
        if(tonesOpen)toneError=true;
        showProofImage();
        printMessage="未能读取底片，原文件没有改动。";
        refreshPrint();
    }
    private void renderProof() {
        boolean keepReference=tonesOpen && referenceShown;
        cancelProof();clearTone();referenceShown=keepReference;
        final int epoch=proofEpoch,view=viewEpoch,toneRevision=toneEpoch;
        final ExposureStore.Shot s=shot;final Recipe r=lab;
        final boolean searchTones=tonesOpen;
        pairedProofPending=searchTones;
        proofed=null;developed=null;proofPlate=null;readFailed=false;
        showProofImage();
        refreshPrint();requestStrips();
        proofJob=proofs.submit(()->{
            Darkroom.Cancel stop=()->proofEpoch!=epoch;
            DevelopedProof outcome=null;
            boolean posted=false;
            try {
                outcome=developProofWithFallback(s,r,searchTones,stop);
                Darkroom.check(stop);
                final DevelopedProof ready=outcome;
                main.post(()->deliverProofSuccess(ready,view,epoch,toneRevision,s,r));
                posted=true;
            }catch(InterruptedIOException cancelled){/* Stale render. */}
            catch(Exception|OutOfMemoryError e){
                main.post(()->deliverProofFailure(view,epoch));
            }finally {
                if(!posted && outcome!=null){
                    outcome.proof.print.recycle();
                    if(outcome.proof.tone!=null)outcome.proof.tone.reference.recycle();
                }
            }
        });
    }
    private String formatPrintRecipeProvenance(){
        if(referenceShown)return "参考视图 · 未加相纸、滤镜与颗粒";
        if(lab==null)return "";
        String suffix="";
        if(recall!=null && recall.hasOriginal()){
            suffix=recall.matchesOriginal(lab)?"（拍摄原配方）":"（已改自拍摄配方）";
        }
        return "配方 · "+lab.summary()+suffix;
    }
    private void refreshPrint(){
        boolean busy=exporting || deleting;
        for(int n=0;n<4;n++){
            boolean choice=lab.paper==n;LinearLayout cell=stripCells[n];cell.setSelected(choice);ui.enabled(cell,!busy);
            int bgKey=(choice?1:0)|(ui.reduceMotion()?2:0);
            if(!Integer.valueOf(bgKey).equals(cell.getTag())){
                cell.setTag(bgKey);
                cell.setBackground(ui.focusableSurface(choice?INK:PAPER_STRIP,choice?RED:0,4,true,RIPPLE_SUBTLE));
            }
            stripTitles[n].setText((choice?"✓ ":"")+Recipe.PAPERS[n]);stripTitles[n].setTextColor(choice?PAPER:INK);
            cell.setContentDescription("试条 "+(n+1)+"，"+Recipe.PAPERS[n]+(choice?"，已选":"")+"。"+Recipe.PAPER_NOTES[n]);
        }
        updateStripControls();
        filterButton.setText("滤镜 · "+Recipe.FILTERS[lab.filter]);grainButton.setText("颗粒 · "+Recipe.GRAINS[lab.grain]);
        Recipe target=recall.target(lab);
        recallButton.setVisibility(target!=null && !referenceShown?View.VISIBLE:View.GONE);
        if(target!=null) {
            String action=recall.undoing(lab)?"撤销还原":"还原拍摄配方";
            recallButton.setText(action);recallButton.setContentDescription(action+"，"+target.summary());
        }
        ui.enabled(recallButton,!busy);
        ui.enabled(filterButton,!busy);ui.enabled(grainButton,!busy);ui.enabled(removeButton,!busy);
        publishButton.setText(readFailed?"重新读取":exporting?"正在保存…":"保存成片");
        ui.enabled(publishButton,!busy && !referenceShown && (readFailed || proofed==lab));
        ViewCompat.setStateDescription(publishButton,referenceShown?"正在看底片参考，请回到当前印相后保存":null);
        String disclosure=tonesOpen?"收起阶调":"阶调";
        if(!disclosure.contentEquals(toneToggle.getText()))toneToggle.setText(disclosure);
        toneToggle.setSelected(tonesOpen);
        ViewCompat.setStateDescription(toneToggle,tonesOpen?"已展开":"已折叠");
        ui.enabled(toneToggle,!busy && (!readFailed || tonesOpen));
        if(printRecipeSummary!=null)printRecipeSummary.setText(formatPrintRecipeProvenance());
        if(toneHint!=null)toneHint.setVisibility(tonesOpen?View.GONE:View.VISIBLE);
        tonePanel.setVisibility(tonesOpen?View.VISIBLE:View.GONE);
        tonePanel.show(tonePreview==null?null:tonePreview.histogram,referenceShown,busy,toneError);
        viewPrint.setVisibility(exported!=null?View.VISIBLE:View.GONE);
        printStatus.setText(printMessage.length()>0?printMessage:proofed==null?"正在显影…":Recipe.PAPER_NOTES[lab.paper]+"。保存为原尺寸黑白 PNG。");
    }
    private void publish(){
        if(exporting || deleting || referenceShown || shot==null || drawingPrint())return;
        exporting=true;final AtomicBoolean cancel=new AtomicBoolean();cancelExport=cancel;
        final ExposureStore.Shot s=shot;final Recipe r=lab;
        printMessage="正在印放原尺寸成片…";exported=null;refreshPrint();
        PUBLISH.execute(()->{
            Uri result=null;String note;
            try {
                result=publisher.save(s,r,cancel::get,percent->main.post(()->{
                    if(alive() && screen==PRINT && exporting && cancelExport==cancel && !cancel.get()) {
                        // The bar never calls the pixels written an exported result.
                        printMessage=percent>=100?"正在等待相册确认…":"正在印放  "+percent+"%";refreshPrint();
                    }
                }));
                note="印相已保存到「图片 / Papergrade」。底片和配方仍只在纸阶内，不会随印相备份。";
            }catch(InterruptedIOException cancelled){note="已取消保存，底片没有改变。";}
            catch(Exception|OutOfMemoryError failed){note="成片未保存。请检查可用空间及相册存储后，再点「保存成片」。";}
            final Uri uri=result;final String text=note;
            main.post(()->{if(alive() && screen==PRINT && cancelExport==cancel){
                exporting=false;cancelExport=null;exported=uri;printMessage=text;refreshPrint();
            }});
        });
    }
    private void confirmRemove(){
        if(exporting || deleting)return;
        new AlertDialog.Builder(this).setTitle("删除这张本机底片？")
                .setMessage("原片、印样和配方都会从纸阶删除，无法恢复。已经保存到系统相册的成片不受影响。")
                .setNegativeButton("保留",null).setPositiveButton("删除底片",(d,w)->{
                    deleting=true;cancelProof();clearTone();clearStrips();showProofImage();refreshPrint();
                    ExposureStore.Shot s=shot;
                    DISK.execute(()->{
                        try{
                            store.remove(s);ContactAdapter.evict(s.id);
                            main.post(()->{
                                archiveRemoved(s.id);
                                if(alive() && screen==PRINT && shot==s){
                                    deleting=false;returnFromPrint();toast("已删除本机底片。");
                                }
                            });
                        }
                        catch(IOException failure){main.post(()->{if(alive()){deleting=false;printMessage="未能删除这张底片。";renderProof();}});}
                    });
                }).show();
    }
    private void toast(String text){Toast.makeText(this,text,Toast.LENGTH_LONG).show();}
}
