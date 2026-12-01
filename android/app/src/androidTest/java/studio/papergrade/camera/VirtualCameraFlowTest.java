package studio.papergrade.camera;

import android.Manifest;
import android.app.Instrumentation;
import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.Context;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Rect;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.Drawable;
import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraManager;
import android.media.ExifInterface;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.MediaStore;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.PixelCopy;
import android.view.View;
import android.view.ViewGroup;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.GridView;
import android.widget.ImageView;
import android.widget.TextView;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.test.core.app.ActivityScenario;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;
import org.junit.runner.RunWith;
import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.LinkedHashSet;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Function;
import java.util.function.Predicate;
import static org.junit.Assert.*;
import static org.junit.Assume.assumeTrue;

/** Explicitly opted-in smoke coverage of the actual launcher, CameraX and a disposable AVD.
 * Does NOT stand in for a physical camera, an optical image, or a full privacy/permission test. */
@RunWith(AndroidJUnit4.class)
public final class VirtualCameraFlowTest {
    private static final String SHUTTER="快门，拍摄一张底片";
    private static final String CONTACT="打开接触印样，查看本机底片";
    private static final String PROOF="这张底片的黑白印放预览";
    private static final String REFERENCE="这张底片的中性灰阶参考，未应用相纸、滤镜或颗粒。";
    private static final String PICTURES="Pictures/Papergrade/";

    @Test(timeout=285_000L)
    public void rearCameraFrameThenShutterThenReopenedNegativeThenPrint() throws Exception {
        String optIn=InstrumentationRegistry.getArguments().getString("papergradeVirtualCamera");
        assumeTrue("Virtual camera smoke test is opt-in on a disposable AVD", "true".equalsIgnoreCase(optIn));
        requireAndroidEmulator();
        Instrumentation inst=InstrumentationRegistry.getInstrumentation();
        Context app=inst.getTargetContext();
        requireRearCamera(app);
        if(app.checkSelfPermission(Manifest.permission.CAMERA)!=PackageManager.PERMISSION_GRANTED)
            inst.getUiAutomation().grantRuntimePermission(app.getPackageName(),Manifest.permission.CAMERA);
        assertEquals("Only the app's CAMERA grant is needed",PackageManager.PERMISSION_GRANTED,
                app.checkSelfPermission(Manifest.permission.CAMERA));

        ExposureStore disk=new ExposureStore(app);
        Set<String> before=existingDirectories(app);
        List<ExposureStore.Shot> owned=new ArrayList<>(2);
        byte[] latestBeforeReview;
        Set<Long> latestBeforePublish;
        Uri ownPrint=null;
        try {
            try(ActivityScenario<CameraActivity> camera=ActivityScenario.launch(CameraActivity.class)){
                await("camera content inset from system bars and cutouts",8000,()->read(camera,root->{
                    View host=((ViewGroup)root).getChildAt(0);
                    if(host==null)return null;
                    WindowInsetsCompat window=ViewCompat.getRootWindowInsets(host);
                    if(window==null)return null;
                    Insets safe=window.getInsets(WindowInsetsCompat.Type.systemBars()|WindowInsetsCompat.Type.displayCutout());
                    return host.getPaddingLeft()==safe.left && host.getPaddingTop()==safe.top
                            && host.getPaddingRight()==safe.right && host.getPaddingBottom()==safe.bottom?Boolean.TRUE:null;
                }));
                readyCamera(camera);
                assertRealMonoPreview(camera);
                assertCentredShutter(camera);
                Set<String> taken=new HashSet<>(before);
                ExposureStore.Shot first=captureThroughShutter(inst,camera,disk,taken,owned);
                int firstCentre=assertCentredShutter(camera);
                ExposureStore.Shot second=captureThroughShutter(inst,camera,disk,taken,owned);
                assertNotEquals("Each deliberate shutter tap creates its own durable UUID",first.id,second.id);
                assertEquals("Recent updates must not shift the centered shutter",firstCentre,assertCentredShutter(camera));
                latestBeforeReview=sha256(second.negative());
                latestBeforePublish=matchingPrints(app.getContentResolver(),second.id);

                tap(inst,await("real latest negative directly from camera",8000,
                        ()->read(camera,root->point(root,described(recentName(second)),true))));
                await("production print view has the latest code and Camera origin",12_000,
                        ()->read(camera,root->reviewMatches(root,second,"返回相机")?Boolean.TRUE:null));
                // The route survives a real Activity recreation while the print is active.
                camera.recreate();
                await("recreated direct review still belongs to camera and latest UUID",12_000,
                        ()->read(camera,root->reviewMatches(root,second,"返回相机")?Boolean.TRUE:null));
                tap(inst,await("direct review returns to Camera",8000,
                        ()->read(camera,root->point(root,described("返回相机"),true))));
                readyCamera(camera);
                awaitRecentImage(camera,second);
            }

            // New Activity, not cached navigation or caller identity; recent restores from files.
            final ExposureStore.Shot newest=new ExposureStore(app).read(owned.get(1).id);
            final ExposureStore.Shot reopened=new ExposureStore(app).read(owned.get(0).id);
            assertTrue(newest.negative().isFile() && newest.negative().length()>1024);
            assertArrayEquals("Direct review leaves newest negative untouched",latestBeforeReview,sha256(newest.negative()));
            assertEquals("Opening latest did not add a photo",latestBeforePublish,matchingPrints(app.getContentResolver(),newest.id));
            File jpeg=reopened.negative();
            File expected=new File(new File(new File(app.getNoBackupFilesDir(),"exposures-v1"),reopened.id),"negative.jpg");
            assertEquals(expected.getCanonicalFile(),jpeg.getCanonicalFile());
            assertTrue("An actual nonempty JPEG is required",jpeg.isFile() && jpeg.length()>1024);
            try(DataInputStream in=new DataInputStream(new FileInputStream(jpeg))){
                assertEquals("JPEG SOI",0xffd8,in.readUnsignedShort());
            }
            byte[] original=sha256(jpeg);
            Darkroom.Source negative=new Darkroom.Source(jpeg);
            assertTrue("Usable photo dimensions",negative.layout.w>=120 && negative.layout.h>=120);

            try(ActivityScenario<CameraActivity> gallery=ActivityScenario.launch(CameraActivity.class)){
                readyCamera(gallery);awaitRecentImage(gallery,newest);
                tap(inst,await("contact sheet control in the camera header",8000,()->read(gallery,root->point(root,described(CONTACT),true))));
                tap(inst,await("the earlier negative's actual contact sheet tile",9000,
                        ()->read(gallery,root->contactTile(root,reopened.id))));
                await("older UUID opens the same print room but returns to the sheet",18_000,
                        ()->read(gallery,root->reviewMatches(root,reopened,"返回印样")?Boolean.TRUE:null));
                ContentResolver resolver=app.getContentResolver();
                Set<Long> preexisting=matchingPrints(resolver,reopened.id);
                int grade=(reopened.recipe.paper+1)%Recipe.PAPERS.length;
                String strip="试条 "+(grade+1)+"，"+Recipe.PAPERS[grade];
                exerciseStripPositions(inst,gallery,negative.layout);
                exerciseTonalPanel(inst,gallery,strip);
                // Paper selection changed the whole print, but not the viewing window or its four looks.
                awaitRegion(gallery,"右上",null);
                ImageReading beforeWhole=read(gallery,root->reading(root,PROOF));assertNotNull(beforeWhole);
                chooseStripRegion(inst,gallery,"整张");
                awaitRegion(gallery,"整张",beforeWhole.bitmap);
                // Also save while a detail remains active: this still publishes the whole PNG.
                chooseStripRegion(inst,gallery,"左上");
                awaitRegion(gallery,"左上",beforeWhole.bitmap);
                await("selected, re-rendered, original-size proof",15_000,()->read(gallery,root->{
                    View selected=find(root,v->description(v).startsWith(strip) && v.isSelected());
                    return selected!=null && proofsReady(root) && visibleText(root).contains(
                            negative.layout.w+" × "+negative.layout.h)?Boolean.TRUE:null;
                }));
                await("recipe saved against the same exposure",4000,
                        ()->disk.printRecipe(reopened).paper==grade?Boolean.TRUE:null);
                assertEquals("Opening reference, selecting paper and folding do not publish",preexisting,
                        matchingPrints(resolver,reopened.id));
                tap(inst,await("enabled save print control",8000,
                        ()->read(gallery,root->point(root,text("保存成片"),true))));
                await("UI confirms scoped publication",24_000,()->{
                    String note=read(gallery,VirtualCameraFlowTest::visibleText);
                    assertFalse(note,note.contains("成片未保存"));
                    return note.contains("查看已保存的成片")?Boolean.TRUE:null;
                });
                Set<Long> after=await("unique published print in Pictures/Papergrade/",8000,()->{
                    Set<Long> result=matchingPrints(resolver,reopened.id);
                    result.removeAll(preexisting);
                    return result.isEmpty()?null:result;
                });
                assertEquals("One save must publish one new MediaStore row",1,after.size());
                ownPrint=ContentUris.withAppendedId(collection(),after.iterator().next());
                assertPng(resolver,ownPrint,negative.layout);
                assertArrayEquals("Selecting a grade and exporting never change the JPEG",original,sha256(jpeg));
                assertArrayEquals("Reviewing the newer negative does not modify it",latestBeforeReview,sha256(newest.negative()));
                assertEquals("No print added by direct review of the newer negative",latestBeforePublish,matchingPrints(resolver,newest.id));
                tap(inst,await("return to the contact sheet from its print room",8000,
                        ()->read(gallery,root->point(root,described("返回印样"),true))));
                await("actual contact sheet returned, not Camera",8000,
                        ()->read(gallery,root->find(root,text("接触印样"))!=null && find(root,described(SHUTTER))==null?Boolean.TRUE:null));
            }
        } finally {
            // Touch only the exact newly identified test data. No clearing app data or
            // deleting by broad path. In a failed run an unobserved item may remain on the AVD.
            try {if(ownPrint!=null)app.getContentResolver().delete(ownPrint,null,null);}
            finally {
                for(ExposureStore.Shot shot:owned)if(shot.dir.isDirectory())disk.remove(shot);
            }
        }
    }

    private static void readyCamera(ActivityScenario<CameraActivity> camera) throws Exception {
        await("fresh processed CameraX frame (shutter ready and no error overlay)",20_000,()->{
            String note=read(camera,VirtualCameraFlowTest::visibleText);
            assertFalse(note,note.contains("取景器已暂停") || note.contains("打开取景器"));
            return read(camera,root->point(root,described(SHUTTER),true));
        });
    }
    private static int assertCentredShutter(ActivityScenario<CameraActivity> camera){
        return read(camera,root->{
            View shutter=find(root,described(SHUTTER));assertNotNull(shutter);
            View row=(View)shutter.getParent();
            assertTrue("Shutter must be in the center of the bottom action row",
                    Math.abs(2*shutter.getLeft()+shutter.getWidth()-row.getWidth())<=2);
            return 2*shutter.getLeft()+shutter.getWidth();
        });
    }
    private static ExposureStore.Shot captureThroughShutter(Instrumentation inst,ActivityScenario<CameraActivity> camera,
            ExposureStore store,Set<String> known,List<ExposureStore.Shot> owned) throws Exception {
        // Inject an actual touch. No direct capture method or camera test hook.
        tap(inst,await("visible ready shutter for another JPEG",9000,
                ()->read(camera,root->point(root,described(SHUTTER),true))));
        List<ExposureStore.Shot> found=await("a new durably committed private JPEG",22_000,()->{
            String note=read(camera,VirtualCameraFlowTest::visibleText);
            assertFalse(note,note.contains("没有拍成") || note.contains("底片未能存入") || note.contains("无法准备底片"));
            List<ExposureStore.Shot> fresh=new ArrayList<>();
            for(ExposureStore.Shot s:store.list())if(!known.contains(s.id))fresh.add(s);
            return fresh.isEmpty()?null:fresh;
        });
        assertEquals("One touch makes exactly one new exposure",1,found.size());
        ExposureStore.Shot committed=found.get(0);
        known.add(committed.id);owned.add(committed);
        await("capture completes without leaving Camera",5000,()->read(camera,root->{
            assertNotNull("Never navigate away to print or sheet after exposure",find(root,described(SHUTTER)));
            assertNull(find(root,text("印放台")));assertNull(find(root,text("接触印样")));
            return visibleText(root).contains("已收好底片 "+committed.shortId())?Boolean.TRUE:null;
        }));
        awaitRecentImage(camera,committed);
        return committed;
    }
    private static String recentName(ExposureStore.Shot shot){return "回看最近底片 "+shot.shortId();}
    private static void awaitRecentImage(ActivityScenario<CameraActivity> camera,ExposureStore.Shot expected) throws Exception {
        await("matching recent clickable tile with genuine bounded monochrome raster",12_000,
                ()->read(camera,root->{
                    View tile=find(root,described(recentName(expected)));
                    if(tile==null || !tile.isEnabled())return null;
                    View image=find(tile,v->laidOutBitmap(v)!=null);
                    if(image==null)return null;
                    Bitmap shown=laidOutBitmap(image);
                    assertTrue("Bounded contact raster",Math.max(shown.getWidth(),shown.getHeight())<=288);
                    ProofPixels.distribution(shown); // Exact displayed alpha/R/G/B policy.
                    assertTrue("The result contains scene detail, not an empty swatch",monoStats(shown)[1]>=12);
                    return Boolean.TRUE;
                }));
    }
    private static boolean reviewMatches(View root,ExposureStore.Shot expected,String origin){
        return find(root,described(origin))!=null && visibleText(root).contains("底片 "+expected.shortId())
                && proofsReady(root);
    }

    private static void exerciseStripPositions(Instrumentation inst,ActivityScenario<CameraActivity> gallery,Upright full)
            throws Exception {
        ImageReading paper=awaitRegion(gallery,"整张",null);
        Bitmap baseline=read(gallery,root->cardBitmap(root,1));
        assertNotNull(baseline);
        chooseStripRegion(inst,gallery,"左上");
        // Replace quickly; do not await the old strip job. The final proof must be for the last option.
        chooseStripRegion(inst,gallery,"右上");
        ImageReading placed=awaitRegion(gallery,"右上",paper.bitmap);
        assertSame("Window is only an annotation on the same frame",paper.view,placed.view);
        Bitmap crop=read(gallery,root->cardBitmap(root,1));assertNotNull(crop);
        assertFalse("The actual small paper raster changed, not only its title",baseline.sameAs(crop));
        assertTrue(read(gallery,root->{
            ImageReading visible=reading(root,PROOF);
            return visible!=null && windowEdgeRendered(visible,full);
        }));
    }
    private static void chooseStripRegion(Instrumentation inst,ActivityScenario<CameraActivity> gallery,String label) throws Exception{
        tap(inst,await("native strip-position control",8500,()->read(gallery,root->point(root,
                v->v instanceof TextView && description(v).startsWith("试条位置："),true))));
        tap(inst,await("native single-choice dialog option "+label,8500,()->dialogOption(inst,label)));
    }
    private static Rect dialogOption(Instrumentation inst,String label){
        AccessibilityNodeInfo root=inst.getUiAutomation().getRootInActiveWindow();
        if(root==null)return null;
        boolean dialog=false;
        for(AccessibilityNodeInfo n:root.findAccessibilityNodeInfosByText("试条位置")){
            if("试条位置".contentEquals(n.getText()==null?"":n.getText())){dialog=true;break;}
        }
        if(!dialog)return null;
        for(AccessibilityNodeInfo n:root.findAccessibilityNodeInfosByText(label)){
            if(n.getText()==null || !label.contentEquals(n.getText()) || !n.isVisibleToUser() || !n.isEnabled())continue;
            Rect bounds=new Rect();n.getBoundsInScreen(bounds);
            if(bounds.width()>=16 && bounds.height()>=16)return bounds;
        }
        return null;
    }
    private static ImageReading awaitRegion(ActivityScenario<CameraActivity> gallery,String label,Bitmap unchanged) throws Exception{
        return await("actual "+label+" strips with matched whole-frame proof",12_000,()->read(gallery,root->{
            ImageReading current=reading(root,PROOF);
            if(current==null || !proofsReady(root) || find(root,text("试条位置 · "+label))==null)return null;
            CharSequence desc=ViewCompat.getStateDescription(current.view);
            if("整张".equals(label)?desc!=null:desc==null || !desc.toString().startsWith("试条位置："+label))return null;
            if(unchanged!=null)assertSame("Region does not repaint or crop the full print",unchanged,current.bitmap);
            for(int n=1;n<=4;n++){
                Bitmap b=cardBitmap(root,n);if(b==null)return null;
                ProofPixels.distribution(b);
            }
            return current;
        }));
    }
    private static Bitmap cardBitmap(View root,int n){
        String prefix="试条 "+n+"，";
        View card=find(root,v->description(v).startsWith(prefix));
        View image=find(card,v->laidOutBitmap(v)!=null);
        return laidOutBitmap(image);
    }
    /** Read the actual onDraw result. With the top-right choice the inner left border is
     * 5/8 across the fitted image (with integer source-edge rounding), not the View width. */
    private static boolean windowEdgeRendered(ImageReading seen,Upright full){
        ImageView view=seen.view;
        assertEquals(ImageView.ScaleType.FIT_CENTER,view.getScaleType());
        assertFalse("The outline must not consume preview gestures",view.isClickable() || view.isLongClickable());
        int vw=view.getWidth(),vh=view.getHeight();
        float scale=Math.min((float)vw/seen.bitmap.getWidth(),(float)vh/seen.bitmap.getHeight());
        float dw=seen.bitmap.getWidth()*scale,dh=seen.bitmap.getHeight()*scale;
        float left=(vw-dw)/2,top=(vh-dh)/2;
        int spanW=(3*full.w+7)/8,spanH=(3*full.h+7)/8;
        int x=Math.round(left+dw*(full.w-spanW)/full.w),y=Math.round(top+dh*spanH/(2f*full.h));
        Bitmap onScreen=Bitmap.createBitmap(vw,vh,Bitmap.Config.ARGB_8888);
        try{
            view.draw(new Canvas(onScreen));
            int radius=Math.max(2,Math.round(2*view.getResources().getDisplayMetrics().density));
            for(int dx=-radius;dx<=radius;dx++){
                if(x+dx<0 || x+dx>=vw || y<0 || y>=vh)continue;
                int p=onScreen.getPixel(x+dx,y),r=(p>>>16)&255,b=p&255;
                // The warm registration line is not encoded in the achromatic print bitmap.
                if(r-b>=8 && r>=180)return true;
            }
            return false;
        }finally{onScreen.recycle();}
    }

    private static void exerciseTonalPanel(Instrumentation inst,ActivityScenario<CameraActivity> gallery,
                                          String alternateStrip) throws Exception {
        assertNull("Default/folded mode never shows tonal legend",read(gallery,root->legend(root,"底片灰阶")));
        tap(inst,await("collapsed tonal disclosure",8000,()->read(gallery,root->point(root,text("阶调"),true))));
        ImageReading paper=await("expanded histogram for this displayed print",12_000,()->read(gallery,root->{
            ImageReading r=reading(root,PROOF);
            return r!=null && legend(root,"底片灰阶")!=null && legend(root,"当前印相")!=null?r:null;
        }));
        tap(inst,await("compare neutral JPEG from print panel",8000,
                ()->read(gallery,root->point(root,text("看底片参考"),true))));
        ImageReading original=await("reference image displayed and actual Save disabled",10_000,()->read(gallery,root->{
            ImageReading r=reading(root,REFERENCE);
            return r!=null && referenceControls(root)?r:null;
        }));
        assertSame("Toggle the existing ImageView, not a differently sized card",paper.view,original.view);
        assertEquals("Identical preview rectangle",paper.rect,original.rect);
        assertEquals(paper.bitmap.getWidth(),original.bitmap.getWidth());assertEquals(paper.bitmap.getHeight(),original.bitmap.getHeight());
        assertFalse("Switch button really changes the displayed pixels",paper.bitmap.sameAs(original.bitmap));
        int[] base=ProofPixels.distribution(original.bitmap);
        assertTraceText(read(gallery,root->legend(root,"底片灰阶")),base);
        assertTraceText(read(gallery,root->legend(root,"当前印相")),ProofPixels.distribution(paper.bitmap));

        // Deliberately choose paper while still looking at the neutral reference.
        tap(inst,await("alternate paper from reference mode",8000,
                ()->read(gallery,root->point(root,v->description(v).startsWith(alternateStrip),true))));
        ImageReading forNewPaper=await("new paper leaves reference intent and never unlocks Save",12_000,
                ()->read(gallery,root->{
                    View selected=find(root,v->description(v).startsWith(alternateStrip) && v.isSelected());
                    if(selected==null)return null;
                    assertTrue("The reference return control stays enabled, and Save stays disabled",referenceControls(root));
                    assertNull("Do not relabel a retained print as current on selection",reading(root,PROOF));
                    return legend(root,"当前印相")==null?null:reading(root,REFERENCE);
                }));
        assertTrue("Changing paper cannot change the neutral JPEG view",original.bitmap.sameAs(forNewPaper.bitmap));
        assertTrue("do not offer a shutter reset while showing a neutral reference",
                read(gallery,root->{View button=find(root,text("还原拍摄配方"));return button==null || !button.isShown();}));
        assertTraceText(read(gallery,root->legend(root,"底片灰阶")),base);
        tap(inst,await("deliberate return to the newly selected print",8000,
                ()->read(gallery,root->point(root,text("回当前印相"),true))));
        ImageReading changed=await("only explicit return restores the current print and Save",9000,()->read(gallery,root->{
            ImageReading r=reading(root,PROOF);
            return r!=null && proofsReady(root)?r:null;
        }));
        assertFalse("Actual selected paper changes developed pixels",paper.bitmap.sameAs(changed.bitmap));
        assertTraceText(read(gallery,root->legend(root,"当前印相")),ProofPixels.distribution(changed.bitmap));
        tap(inst,await("restore original shutter look",8000,()->read(gallery,root->point(root,text("还原拍摄配方"),true))));
        await("original image again under the matching undo label",12_000,()->read(gallery,root->{
            ImageReading r=reading(root,PROOF);View undo=find(root,text("撤销还原"));
            return r!=null && proofsReady(root) && undo!=null && undo.isShown() && paper.bitmap.sameAs(r.bitmap)?Boolean.TRUE:null;
        }));
        tap(inst,await("undo only this restore",8000,()->read(gallery,root->point(root,text("撤销还原"),true))));
        await("prior working pixels are back before explicit publication",12_000,()->read(gallery,root->{
            ImageReading r=reading(root,PROOF);View grade=find(root,v->description(v).startsWith(alternateStrip) && v.isSelected());
            return grade!=null && r!=null && proofsReady(root) && changed.bitmap.sameAs(r.bitmap)?Boolean.TRUE:null;
        }));
        tap(inst,await("collapse tonal proof",8000,()->read(gallery,root->point(root,text("收起阶调"),true))));
        await("folded print has no reference/trace controls",8_000,()->read(gallery,root->
                legend(root,"底片灰阶")==null && find(root,text("看底片参考"))==null && proofsReady(root)?Boolean.TRUE:null));
    }
    private static boolean referenceControls(View root){
        View save=find(root,text("保存成片")),back=find(root,text("回当前印相"));
        return save!=null && !save.isEnabled() && back!=null && back.isEnabled();
    }
    private static final class ImageReading{
        final ImageView view;final Bitmap bitmap;final Rect rect;
        ImageReading(ImageView view,Bitmap bitmap){
            this.view=view;this.bitmap=bitmap;
            int[] loc=new int[2];view.getLocationOnScreen(loc);
            rect=new Rect(loc[0],loc[1],loc[0]+view.getWidth(),loc[1]+view.getHeight());
        }
    }
    private static ImageReading reading(View root,String description){
        View candidate=find(root,described(description));
        Bitmap bitmap=laidOutBitmap(candidate);
        return bitmap==null?null:new ImageReading((ImageView)candidate,bitmap);
    }
    private static Bitmap laidOutBitmap(View candidate){
        if(!(candidate instanceof ImageView) || !candidate.isLaidOut()
                || candidate.getWidth()<=0 || candidate.getHeight()<=0)return null;
        Drawable drawable=((ImageView)candidate).getDrawable();
        if(!(drawable instanceof BitmapDrawable))return null;
        // setImageBitmap(null) can leave a BitmapDrawable shell during an asynchronous proof swap.
        Bitmap bitmap=((BitmapDrawable)drawable).getBitmap();
        return bitmap!=null && !bitmap.isRecycled() && bitmap.getWidth()>0 && bitmap.getHeight()>0?bitmap:null;
    }
    private static String legend(View root,String prefix){
        View v=find(root,x->x instanceof TextView && description(x).startsWith(prefix+"，"));
        return v==null?null:((TextView)v).getText().toString();
    }
    private static void assertTraceText(String label,int[] bins){
        assertNotNull("Accessible trace legend must exist",label);
        assertTrue(label,label.contains("暗端 "+ProofPixels.endpoint(bins,0)));
        assertTrue(label,label.contains("亮端 "+ProofPixels.endpoint(bins,31)));
    }

    private static void requireAndroidEmulator(){
        String fingerprint=(Build.FINGERPRINT+" "+Build.PRODUCT+" "+Build.MODEL).toLowerCase(Locale.ROOT);
        String hardware=Build.HARDWARE.toLowerCase(Locale.ROOT);
        assertTrue("Refusing camera permission/use on a non-Android-emulator: "+Build.FINGERPRINT+" / "+Build.HARDWARE,
                (hardware.equals("ranchu") || hardware.equals("goldfish"))
                && (fingerprint.contains("sdk_gphone") || fingerprint.contains("generic") || fingerprint.contains("emulator")));
    }
    private static void requireRearCamera(Context app) throws Exception {
        CameraManager manager=app.getSystemService(CameraManager.class);
        assertNotNull(manager);
        boolean rear=false;
        for(String id:manager.getCameraIdList()){
            Integer facing=manager.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING);
            if(facing!=null && facing==CameraCharacteristics.LENS_FACING_BACK){rear=true;break;}
        }
        assertTrue("Opted in, but no rear camera: start the disposable emulator with -camera-back emulated -camera-front none",rear);
    }

    @FunctionalInterface private interface Poll<T>{T sample() throws Exception;}
    private static <T> T await(String state,long timeout,Poll<T> fn) throws Exception {
        long deadline=SystemClock.elapsedRealtime()+timeout;
        do{
            T v=fn.sample();
            if(v!=null)return v;
            SystemClock.sleep(100);
        }while(SystemClock.elapsedRealtime()<deadline);
        throw new AssertionError("Timed out after "+timeout+" ms waiting for "+state);
    }
    private static <T> T read(ActivityScenario<CameraActivity> s,Function<View,T> action){
        AtomicReference<T> result=new AtomicReference<>();
        s.onActivity(a->result.set(action.apply(a.findViewById(android.R.id.content))));
        return result.get();
    }
    private static View find(View root,Predicate<View> match){
        if(root==null || !root.isShown())return null;
        if(match.test(root))return root;
        if(root instanceof ViewGroup){
            ViewGroup g=(ViewGroup)root;
            for(int i=0;i<g.getChildCount();i++){
                View v=find(g.getChildAt(i),match);
                if(v!=null)return v;
            }
        }
        return null;
    }
    private static String description(View v){return v.getContentDescription()==null?"":v.getContentDescription().toString();}
    private static Predicate<View> text(String expected){
        return v->v instanceof TextView && expected.contentEquals(((TextView)v).getText());
    }
    private static Predicate<View> described(String expected){return v->expected.equals(description(v));}
    private static String visibleText(View root){
        StringBuilder out=new StringBuilder();
        find(root,v->{if(v instanceof TextView)out.append(((TextView)v).getText()).append(" | ");return false;});
        return out.toString();
    }
    private static Rect point(View root,Predicate<View> p,boolean reveal){return visiblePoint(find(root,p),reveal);}
    private static Rect visiblePoint(View v,boolean reveal){
        if(v==null || !v.isEnabled() || v.getWidth()<=0 || v.getHeight()<=0)return null;
        if(reveal)v.requestRectangleOnScreen(new Rect(0,0,v.getWidth(),v.getHeight()),true);
        Rect global=new Rect();
        if(!v.getGlobalVisibleRect(global))return null;
        int[] rootScreen=new int[2];
        v.getRootView().getLocationOnScreen(rootScreen);
        global.offset(rootScreen[0],rootScreen[1]);
        return global.width()>=16 && global.height()>=16 ? global:null;
    }
    private static Rect contactTile(View root,String id){
        GridView grid=(GridView)find(root,v->v instanceof GridView);
        if(grid==null || grid.getAdapter()==null)return null;
        for(int i=0;i<grid.getCount();i++){
            Object item=grid.getItemAtPosition(i);
            if(!(item instanceof ExposureStore.Shot) || !id.equals(((ExposureStore.Shot)item).id))continue;
            int child=i-grid.getFirstVisiblePosition();
            if(child<0 || child>=grid.getChildCount()){grid.setSelection(i);return null;}
            View tile=grid.getChildAt(child);
            if(!description(tile).contains("打开印放台"))return null;
            return visiblePoint(tile,true);
        }
        return null;
    }
    private static void tap(Instrumentation inst,Rect visible){
        long time=SystemClock.uptimeMillis();
        MotionEvent down=MotionEvent.obtain(time,time,MotionEvent.ACTION_DOWN,visible.exactCenterX(),visible.exactCenterY(),0);
        down.setSource(InputDevice.SOURCE_TOUCHSCREEN);
        try{assertTrue("inject tap down",inst.getUiAutomation().injectInputEvent(down,true));}
        finally{down.recycle();}
        MotionEvent up=MotionEvent.obtain(time,SystemClock.uptimeMillis(),MotionEvent.ACTION_UP,visible.exactCenterX(),visible.exactCenterY(),0);
        up.setSource(InputDevice.SOURCE_TOUCHSCREEN);
        try{assertTrue("inject tap up",inst.getUiAutomation().injectInputEvent(up,true));}
        finally{up.recycle();}
    }

    private static void assertRealMonoPreview(ActivityScenario<CameraActivity> camera) throws Exception {
        String[] last={"no surface"};
        try{
            FinderReadout proof=await("rendered finder with true gray channels and scene detail",9000,()->{
                Bitmap frame=Bitmap.createBitmap(128,128,Bitmap.Config.ARGB_8888);
                CountDownLatch copied=new CountDownLatch(1);
                AtomicReference<Integer> result=new AtomicReference<>();
                Rect nativeFrame=new Rect();
                Rect sceneInCopy=new Rect();
                boolean started=Boolean.TRUE.equals(read(camera,root->{
                    FinderSurface f=(FinderSurface)find(root,v->v instanceof FinderSurface);
                    if(f==null || !f.getHolder().getSurface().isValid())return false;
                    nativeFrame.set(f.getHolder().getSurfaceFrame());
                    int width=nativeFrame.width(),height=nativeFrame.height();
                    if(width<=0 || height<=0)return false;
                    Configuration cfg=f.getResources().getConfiguration();
                    boolean wide=cfg.screenWidthDp>cfg.screenHeightDp;
                    int aw=wide?4:3,ah=wide?3:4;
                    float scale=Math.min((float)width/aw,(float)height/ah);
                    int dx=Math.round((width-.70f*aw*scale)*frame.getWidth()/(2f*width));
                    int dy=Math.round((height-.70f*ah*scale)*frame.getHeight()/(2f*height));
                    sceneInCopy.set(dx,dy,frame.getWidth()-dx,frame.getHeight()-dy);
                    if(sceneInCopy.isEmpty())return false;
                    try {
                        // Copy the real displayed/post-conversion surface, including its matte.
                        // Never inspect FinderSurface's pre-surface paper-engine/arithmetic bitmap.
                        PixelCopy.request(f.getHolder().getSurface(),null,frame,
                                code->{result.set(code);copied.countDown();},new Handler(Looper.getMainLooper()));
                        return true;
                    }catch(IllegalArgumentException noBufferYet){return false;}
                }));
                if(started && !copied.await(2,TimeUnit.SECONDS)){
                    last[0]="PixelCopy callback timed out";return null; // target may still be used.
                }
                try{
                    if(!started)return null;
                    int status=result.get();
                    last[0]="PixelCopy "+status+", surface "+nativeFrame.toShortString()+", interior "+sceneInCopy.toShortString();
                    if(status!=PixelCopy.SUCCESS)return null;
                    FinderReadout seen=new FinderReadout(frame,sceneInCopy);
                    last[0]+=", "+seen;
                    return seen.neutral==seen.total && seen.opaque==seen.total
                            && seen.span>=12 && seen.bands>=3?seen:null;
                }finally{frame.recycle();}
            });
            System.out.println("Papergrade virtual finder: "+proof);
        }catch(AssertionError e){
            throw new AssertionError("Virtual finder did not present opaque neutral scene detail ("+last[0]+")",e);
        }
    }
    private static final class FinderReadout{
        final int total,neutral,opaque,span,bands,maxDelta;
        final Set<String> offNeutral=new LinkedHashSet<>();
        FinderReadout(Bitmap frame,Rect interior){
            int w=frame.getWidth(),h=frame.getHeight(),n=0,a=0,worst=0;
            total=w*h;
            int[] pixels=new int[total],tones=new int[256];
            frame.getPixels(pixels,0,w,0,0,w,h);
            for(int y=0,i=0;y<h;y++)for(int x=0;x<w;x++,i++){
                int p=pixels[i],r=(p>>>16)&255,g=(p>>>8)&255,b=p&255;
                int delta=Math.max(r,Math.max(g,b))-Math.min(r,Math.min(g,b));
                if(delta==0)n++;
                else if(offNeutral.size()<10)offNeutral.add(String.format(Locale.ROOT,"#%06X",p&0xffffff));
                worst=Math.max(worst,delta);
                if((p>>>24)==255)a++;
                if(interior.contains(x,y))tones[r]++;
            }
            neutral=n;opaque=a;maxDelta=worst;
            // Ignore extreme/edge samples. A blank frame or a matte edge cannot supply multiple
            // well-populated interior tone bands even if its single brightest pixel is white.
            int population=interior.width()*interior.height();
            span=percentile(tones,population*95/100)-percentile(tones,population*5/100);
            int distinct=0;
            for(int band=0;band<16;band++){
                int mass=0;
                for(int tone=band*16;tone<(band+1)*16;tone++)mass+=tones[tone];
                if(mass>=Math.max(12,population/100))distinct++;
            }
            bands=distinct;
        }
        private static int percentile(int[] histogram,int rank){
            int count=0;
            for(int i=0;i<histogram.length;i++)if((count+=histogram[i])>rank)return i;
            return 255;
        }
        @Override public String toString(){
            return (total-neutral)+"/"+total+" non-neutral, max channel delta "+maxDelta
                    +", examples "+offNeutral+", opaque "+opaque+", indoor-scene percentile span "+span+", bands "+bands;
        }
    }
    private static int[] monoStats(Bitmap b){
        int nonGray=0,low=255,high=0;
        for(int j=0;j<48;j++)for(int i=0;i<48;i++){
            int px=b.getPixel(i*b.getWidth()/48,j*b.getHeight()/48);
            int r=(px>>>16)&255,g=(px>>>8)&255,blue=px&255;
            if(Math.max(r,Math.max(g,blue))-Math.min(r,Math.min(g,blue))>1)nonGray++;
            low=Math.min(low,r);high=Math.max(high,r);
        }
        return new int[]{nonGray,high-low};
    }
    private static boolean proofsReady(View root){
        ImageReading shown=reading(root,PROOF);
        if(shown==null)return false;
        int[] stats=monoStats(shown.bitmap);
        if(stats[0]!=0 || stats[1]<12)return false;
        for(int i=1;i<=4;i++){
            final String prefix="试条 "+i+"，";
            View strip=find(root,v->description(v).startsWith(prefix));
            if(strip==null || find(strip,v->laidOutBitmap(v)!=null)==null)return false;
        }
        View ready=find(root,text("保存成片"));
        return ready!=null && ready.isEnabled();
    }
    private static Set<String> existingDirectories(Context app){
        // Read-only baseline. Also exclude recoverable staged IDs from a preceding interrupted run.
        File root=new File(app.getNoBackupFilesDir(),"exposures-v1");
        File[] dirs=root.listFiles();
        Set<String> result=new HashSet<>();
        if(dirs!=null)for(File f:dirs){
            String name=f.getName();
            result.add(name.startsWith(".writing-")?name.substring(".writing-".length()):name);
        }
        return result;
    }
    private static Uri collection(){return MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY);}
    private static Set<Long> matchingPrints(ContentResolver r,String shotId){
        Set<Long> result=new HashSet<>();
        String where=MediaStore.Images.Media.DISPLAY_NAME+" LIKE ? AND "+MediaStore.Images.Media.RELATIVE_PATH+" = ? AND "
                +MediaStore.Images.Media.MIME_TYPE+" = ? AND "+MediaStore.Images.Media.IS_PENDING+" = 0";
        String[] args={"Papergrade-%-"+shotId.substring(0,6)+".png",PICTURES,"image/png"};
        try(Cursor c=r.query(collection(),new String[]{MediaStore.Images.Media._ID},where,args,null)){
            assertNotNull("MediaStore query",c);
            while(c.moveToNext())result.add(c.getLong(0));
        }
        return result;
    }
    private static void assertPng(ContentResolver r,Uri uri,Upright pixels) throws IOException{
        try(InputStream raw=r.openInputStream(uri)){
            assertNotNull(raw);
            DataInputStream in=new DataInputStream(raw);
            assertEquals(0x89504e470d0a1a0aL,in.readLong());
            assertEquals(13,in.readInt());
            assertEquals(0x49484452,in.readInt()); // IHDR
            assertEquals("Full upright width",pixels.w,in.readInt());
            assertEquals("Full upright height",pixels.h,in.readInt());
            assertEquals(8,in.readUnsignedByte());assertEquals("One actual grayscale channel",0,in.readUnsignedByte());
        }
        try(InputStream raw=r.openInputStream(uri)){
            assertNotNull(raw);ExifInterface metadata=new ExifInterface(raw);
            assertNull(metadata.getAttribute(ExifInterface.TAG_GPS_LATITUDE));
            assertNull(metadata.getAttribute(ExifInterface.TAG_GPS_LONGITUDE));
        }
        try(InputStream raw=r.openInputStream(uri)){
            assertNotNull(raw);
            BitmapFactory.Options o=new BitmapFactory.Options();
            o.inSampleSize=1;
            while(Math.max(pixels.w,pixels.h)/o.inSampleSize>500)o.inSampleSize*=2;
            Bitmap print=BitmapFactory.decodeStream(raw,null,o);
            assertNotNull(print);
            try {
                int[] stats=monoStats(print);
                assertEquals("Monochrome decoded file",0,stats[0]);assertTrue("Not a blank print",stats[1]>=12);
            }finally{print.recycle();}
        }
    }
    private static byte[] sha256(File file) throws Exception {
        MessageDigest digest=MessageDigest.getInstance("SHA-256");
        try(InputStream in=new FileInputStream(file)){
            byte[] chunk=new byte[8192];int n;
            while((n=in.read(chunk))!=-1)digest.update(chunk,0,n);
        }
        return digest.digest();
    }
}
