package studio.papergrade.camera;

import android.content.Context;
import android.content.res.Configuration;
import android.hardware.display.DisplayManager;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import android.util.Rational;
import android.util.Size;
import android.view.Display;
import android.view.OrientationEventListener;
import android.view.Surface;
import androidx.activity.ComponentActivity;
import androidx.camera.core.*;
import androidx.camera.core.resolutionselector.AspectRatioStrategy;
import androidx.camera.core.resolutionselector.ResolutionSelector;
import androidx.camera.core.resolutionselector.ResolutionStrategy;
import androidx.camera.lifecycle.ProcessCameraProvider;
import com.google.common.util.concurrent.ListenableFuture;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

/** Binds only Analysis + JPEG Capture. A common ViewPort aligns the saved crop and the actual
 * processed finder on the sensor; there is no invisible color Preview as a fallback. */
final class CameraRig {
    interface Events {
        void applied(boolean front);
        void trouble(String message);
        void exposureResult(boolean restoredOrApplied);
        void shutterResult(ExposureStore.Shot shot,String error);
    }
    private final ComponentActivity activity;
    private final ExposureStore store;
    private final ExecutorService disk;
    private final ExecutorService analyzer=Executors.newSingleThreadExecutor();
    private final Handler main=new Handler(Looper.getMainLooper());
    private final Events events;
    private final OrientationEventListener pose;
    private final DisplayManager displays;
    private final DisplayManager.DisplayListener displayListener;
    private ProcessCameraProvider provider;
    private Camera camera;
    private ImageAnalysis analysis;
    private ImageCapture capture;
    private FinderSurface finder;
    private volatile Recipe recipe;
    private volatile long generation;
    private Recipe shown;
    private boolean biasBusy;
    private volatile long exposureEpoch;
    private volatile long lastDrawn;
    private int shutterRotation;
    private boolean front;
    private Runnable watchdog;

    CameraRig(ComponentActivity a,ExposureStore s,ExecutorService disk,Events events) {
        activity=a;store=s;this.disk=disk;this.events=events;
        pose=new OrientationEventListener(a) {
            @Override public void onOrientationChanged(int angle) {
                if(angle==ORIENTATION_UNKNOWN) return;
                // Small dead zones around the diagonals prevent horizon jitter at shutter time.
                if(angle<=37 || angle>=323) shutterRotation=Surface.ROTATION_0;
                else if(angle>=53 && angle<=127) shutterRotation=Surface.ROTATION_270;
                else if(angle>=143 && angle<=217) shutterRotation=Surface.ROTATION_180;
                else if(angle>=233 && angle<=307) shutterRotation=Surface.ROTATION_90;
            }
        };
        displays=(DisplayManager)a.getSystemService(Context.DISPLAY_SERVICE);
        displayListener=new DisplayManager.DisplayListener(){
            public void onDisplayAdded(int id){}
            public void onDisplayRemoved(int id){}
            public void onDisplayChanged(int id){
                Display d=finder==null?null:finder.getDisplay();
                if(analysis!=null && d!=null && d.getDisplayId()==id) analysis.setTargetRotation(d.getRotation());
            }
        };
    }
    void start(FinderSurface surface,Recipe current) {
        stop();long token=generation;
        finder=surface;recipe=current;shown=null;
        surface.begin(token,this::focus);surface.expect(current);
        int rotation=surface.getDisplay()==null?activity.getWindowManager().getDefaultDisplay().getRotation():surface.getDisplay().getRotation();
        shutterRotation=rotation;
        displays.registerDisplayListener(displayListener,main);
        if(pose.canDetectOrientation()) pose.enable();
        ListenableFuture<ProcessCameraProvider> f;
        try{f=ProcessCameraProvider.getInstance(activity);}
        catch(RuntimeException unavailable){fail(token,"此设备的镜头暂不可用。");return;}
        f.addListener(()->{
            if(token!=generation)return;
            try {
                provider=f.get();
                CameraSelector lens;
                if(provider.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)){lens=CameraSelector.DEFAULT_BACK_CAMERA;front=false;}
                else if(provider.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA)){lens=CameraSelector.DEFAULT_FRONT_CAMERA;front=true;}
                else {fail(token,"没有找到可用的镜头。底片仍可从接触印样打开。");return;}
                ResolutionSelector low=new ResolutionSelector.Builder()
                        .setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
                        .setResolutionStrategy(new ResolutionStrategy(new Size(640,480),ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER)).build();
                analysis=new ImageAnalysis.Builder().setTargetRotation(rotation).setResolutionSelector(low)
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888).build();
                capture=new ImageCapture.Builder().setTargetRotation(rotation)
                        .setCaptureMode(ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY)
                        .setJpegQuality(96).setFlashMode(ImageCapture.FLASH_MODE_OFF).build();
                boolean wide=activity.getResources().getConfiguration().orientation==Configuration.ORIENTATION_LANDSCAPE;
                ViewPort port=new ViewPort.Builder(wide?new Rational(4,3):new Rational(3,4),rotation)
                        .setScaleType(ViewPort.FILL_CENTER).build();
                UseCaseGroup group=new UseCaseGroup.Builder().setViewPort(port).addUseCase(analysis).addUseCase(capture).build();
                final long[] last={0};final Recipe[] delivered={null};final long[] seenExposure={-1};final boolean[] failed={false};
                analysis.setAnalyzer(analyzer,img->{
                    try {
                        long now=SystemClock.elapsedRealtimeNanos();
                        if(token!=generation || failed[0] || now-last[0]<40_000_000L) return;
                        last[0]=now;Recipe r=recipe;long ev=exposureEpoch;
                        if(surface.drawFrame(img,r,token)) {
                            lastDrawn=SystemClock.elapsedRealtime();
                            if(delivered[0]==r && seenExposure[0]==ev)return;
                            delivered[0]=r;seenExposure[0]=ev;
                            main.post(()->{if(token==generation && recipe==r && ev==exposureEpoch && !biasBusy){shown=r;events.applied(front);}});
                        }
                    } catch(IllegalStateException disappearingSurface) {
                        // Activity/surface may stop while the analysis callback is finishing.
                    } catch(RuntimeException|OutOfMemoryError unexpected){
                        failed[0]=true;Log.w("Papergrade","Mono finder",unexpected);
                        main.post(()->fail(token,"黑白取景暂时不可用。请重新打开镜头。"));
                    } finally {img.close();}
                });
                camera=provider.bindToLifecycle(activity,lens,group);
                camera.getCameraInfo().getCameraState().observe(activity,state->{
                    if(token!=generation || state==null || state.getError()==null) return;
                    main.post(()->fail(token,"镜头被占用、断开或被系统停用。请检查相机开关后重试。"));
                });
                lastDrawn=SystemClock.elapsedRealtime();
                watchdog=new Runnable(){
                    @Override public void run(){
                        if(token!=generation)return;
                        if(SystemClock.elapsedRealtime()-lastDrawn>=9000) {
                            fail(token,"没有收到黑白画面。请检查相机开关，或关闭其他相机后重试。");
                        } else main.postDelayed(this,4000);
                    }
                };
                main.postDelayed(watchdog,10000);
            } catch(Exception unavailable) {
                Log.w("Papergrade","Camera binding",unavailable);
                fail(token,"未能打开镜头。请检查相机权限，再试一次。");
            }
        },activity.getMainExecutor());
    }
    private void fail(long token,String message) {if(token==generation){stop();events.trouble(message);}}
    void setRecipe(Recipe r) {recipe=r;shown=null;if(finder!=null)finder.expect(r);}
    boolean ready(){return capture!=null && shown!=null && shown==recipe && !biasBusy;}
    boolean changingExposure(){return biasBusy;}
    static final class Bias {
        final int low,high,index;final double step;
        Bias(int low,int high,int index,double step){this.low=low;this.high=high;this.index=index;this.step=step;}
        String value(){
            if(index==0)return "0";
            String s=String.format(java.util.Locale.ROOT,"%+.2f",index*step);
            while(s.endsWith("0"))s=s.substring(0,s.length()-1);
            return s.endsWith(".")?s.substring(0,s.length()-1):s;
        }
    }
    Bias bias(){
        if(camera==null)return null;
        ExposureState state=camera.getCameraInfo().getExposureState();
        if(!state.isExposureCompensationSupported())return null;
        double step=state.getExposureCompensationStep().doubleValue();
        if(!(step>0 && step<=1))return null;
        int limit=(int)Math.floor(1d/step+1e-8);
        int low=Math.max(-limit,state.getExposureCompensationRange().getLower());
        int high=Math.min(limit,state.getExposureCompensationRange().getUpper());
        return low<high?new Bias(low,high,state.getExposureCompensationIndex(),step):null;
    }
    void shift(int direction){
        Bias b=bias();
        if(!ready() || b==null || biasBusy)return;
        int next=Math.max(b.low,Math.min(b.high,b.index+(direction<0?-1:1)));
        if(next==b.index)return;
        long token=generation;biasBusy=true;shown=null;
        try{
            ListenableFuture<Integer> apply=camera.getCameraControl().setExposureCompensationIndex(next);
            apply.addListener(()->{
                if(token!=generation)return;
                try{
                    if(apply.get()!=next)throw new IllegalStateException("Different exposure applied");
                    biasDone(true);
                }catch(Exception rejected){restoreBias(token,b.index);}
            },activity.getMainExecutor());
        }catch(RuntimeException rejected){restoreBias(token,b.index);}
    }
    private void restoreBias(long token,int previous){
        // Never show a requested EV as confirmed on failure. Restore the last confirmed camera
        // index, then base the readout on the camera's measured ExposureState.
        if(camera==null || generation!=token)return;
        try{
            ListenableFuture<Integer> restore=camera.getCameraControl().setExposureCompensationIndex(previous);
            restore.addListener(()->{
                if(generation!=token)return;
                try{
                    if(restore.get()!=previous)throw new IllegalStateException("EV rollback mismatch");
                    biasDone(false);
                }catch(Exception lost){fail(token,"未能确认曝光补偿。请重新打开镜头。");}
            },activity.getMainExecutor());
        }catch(RuntimeException lost){fail(token,"未能确认曝光补偿。请重新打开镜头。");}
    }
    private void biasDone(boolean success){
        biasBusy=false;shown=null;exposureEpoch++;
        events.exposureResult(success); // One fresh analysed frame must arrive before ready().
    }
    void stop() {
        generation++;shown=null;biasBusy=false;exposureEpoch++;
        if(watchdog!=null){main.removeCallbacks(watchdog);watchdog=null;}
        pose.disable();displays.unregisterDisplayListener(displayListener);
        if(finder!=null){finder.end();finder=null;}
        if(camera!=null)camera.getCameraInfo().getCameraState().removeObservers(activity);
        if(analysis!=null)analysis.clearAnalyzer();
        if(provider!=null) {
            // Only release our own uses, never every use case owned by this process.
            if(analysis!=null && capture!=null)provider.unbind(analysis,capture);
        }
        camera=null;analysis=null;capture=null;
    }
    void close(){stop();analyzer.shutdown();}
    private void focus(float x,float y,int w,int h) {
        if(camera==null || analysis==null) return;
        try {
            SurfaceOrientedMeteringPointFactory factory=new SurfaceOrientedMeteringPointFactory(w,h,analysis);
            FocusMeteringAction action=new FocusMeteringAction.Builder(factory.createPoint(x,y),
                    FocusMeteringAction.FLAG_AF|FocusMeteringAction.FLAG_AE).setAutoCancelDuration(3,TimeUnit.SECONDS).build();
            if(camera.getCameraInfo().isFocusMeteringSupported(action)) camera.getCameraControl().startFocusAndMetering(action);
        } catch(IllegalStateException lensStopped) { /* Close/pause races are harmless. */ }
    }
    /** Freeze both the exact displayed recipe/seed and physical device orientation at the tap. */
    void take() {
        if(!ready()) {events.shutterResult(null,"请等待黑白画面准备好。");return;}
        final long token=generation;final Recipe frozen=shown;final int rotation=shutterRotation;
        disk.execute(()->{
            ExposureStore.Shot staged;
            try {staged=store.stage(frozen);}
            catch(Exception error){result(null,"无法准备底片。请检查设备的可用空间。");return;}
            main.post(()->{
                if(token!=generation || capture==null) {
                    disk.execute(()->store.abort(staged));result(null,"相机已关闭，这次没有拍摄。");return;
                }
                try {
                    capture.setTargetRotation(rotation);
                    ImageCapture.OutputFileOptions options=new ImageCapture.OutputFileOptions.Builder(staged.negative()).build();
                    capture.takePicture(options,disk,new ImageCapture.OnImageSavedCallback() {
                        @Override public void onImageSaved(ImageCapture.OutputFileResults saved) {
                            try {result(store.commit(staged),null);}
                            catch(Exception|OutOfMemoryError e){
                                Log.w("Papergrade","Negative commit",e);store.abort(staged);
                                result(null,"底片未能存入本机。请检查空间，再拍一次。");
                            }
                        }
                        @Override public void onError(ImageCaptureException e){
                            Log.w("Papergrade","Still capture",e);store.abort(staged);
                            result(null,"没有拍成。请保持相机打开，再试一次。");
                        }
                    });
                } catch(RuntimeException unavailable){
                    disk.execute(()->store.abort(staged));result(null,"镜头暂时不可用，请重试。");
                }
            });
        });
    }
    private void result(ExposureStore.Shot shot,String error){main.post(()->events.shutterResult(shot,error));}
}
