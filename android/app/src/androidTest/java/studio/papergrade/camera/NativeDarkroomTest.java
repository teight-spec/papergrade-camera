package studio.papergrade.camera;

import android.content.*;
import android.database.Cursor;
import android.graphics.*;
import android.media.ExifInterface;
import android.net.Uri;
import android.provider.MediaStore;
import android.view.View;
import android.widget.ImageView;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;
import org.junit.runner.RunWith;
import static org.junit.Assert.*;
import java.io.*;
import java.security.MessageDigest;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;

/** Exercises the real Android codecs, platform EXIF reader and scoped MediaStore transaction.
 * Creates only a synthetic private shot and, temporarily, its own generated media row. */
@RunWith(AndroidJUnit4.class)
public final class NativeDarkroomTest {
    private Context isolated() {
        Context target=InstrumentationRegistry.getInstrumentation().getTargetContext();
        String key="papergrade-native-test-"+UUID.randomUUID();
        File work=new File(target.getCacheDir(),key);
        return new ContextWrapper(target) {
            @Override public File getNoBackupFilesDir() {return work;}
            @Override public SharedPreferences getSharedPreferences(String n,int mode){return super.getSharedPreferences(key+"-"+n,mode);}
        };
    }
    private static void negative(File jpeg,int orientation) throws Exception {
        int w=48,h=32;Bitmap original=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888);
        int[] colors={0xffee352b,0xff35bf52,0xff244cf5,0xff494949,0xfff7ce32,0xffdfdeee};
        for(int y=0;y<h;y++)for(int x=0;x<w;x++)original.setPixel(x,y,colors[(y/16)*3+x/16]);
        try(FileOutputStream out=new FileOutputStream(jpeg)){assertTrue(original.compress(Bitmap.CompressFormat.JPEG,99,out));}
        original.recycle();
        ExifInterface exif=new ExifInterface(jpeg.getAbsolutePath());
        exif.setAttribute(ExifInterface.TAG_ORIENTATION,Integer.toString(orientation));
        exif.setAttribute(ExifInterface.TAG_GPS_LATITUDE,"35/1,40/1,51/1");
        exif.setAttribute(ExifInterface.TAG_GPS_LATITUDE_REF,"N");
        exif.setAttribute(ExifInterface.TAG_GPS_LONGITUDE,"139/1,46/1,1/1");
        exif.setAttribute(ExifInterface.TAG_GPS_LONGITUDE_REF,"E");
        exif.saveAttributes();
        assertNotNull(new ExifInterface(jpeg.getAbsolutePath()).getAttribute(ExifInterface.TAG_GPS_LATITUDE));
    }
    private static byte[] digest(File f) throws Exception {
        MessageDigest sha=MessageDigest.getInstance("SHA-256");
        try(InputStream in=new FileInputStream(f)){
            byte[] buf=new byte[4096];int n;while((n=in.read(buf))!=-1)sha.update(buf,0,n);
        }return sha.digest();
    }
    @Test public void realDecodedJpegDrivesProofAndPngForAllExifOrientations() throws Exception {
        Context c=isolated();File dir=c.getNoBackupFilesDir();assertTrue(dir.mkdirs());File jpg=new File(dir,"chart.jpg");
        try{
            for(int o=1;o<=8;o++){
                negative(jpg,o);byte[] before=digest(jpg);
                Recipe r=new Recipe(o%4,(o+1)%4,o%3,1984);
                Darkroom.Source src=new Darkroom.Source(jpg);
                ByteArrayOutputStream out=new ByteArrayOutputStream();
                src.print(out,r,Darkroom.NEVER,p->{});
                Bitmap pub=BitmapFactory.decodeByteArray(out.toByteArray(),0,out.size());
                Bitmap raw=BitmapFactory.decodeFile(jpg.getAbsolutePath());
                Bitmap proof=src.preview(80,r,Darkroom.NEVER);
                try{
                    assertEquals(o>=5?32:48,pub.getWidth());assertEquals(o>=5?48:32,pub.getHeight());
                    assertEquals(pub.getWidth(),proof.getWidth());
                    for(int y=0;y<pub.getHeight();y+=7)for(int x=0;x<pub.getWidth();x+=7){
                        int input=raw.getPixel(src.layout.sx(x,y),src.layout.sy(x,y));
                        int expected=r.film.gray(Color.red(input),Color.green(input),Color.blue(input),x,y);
                        int v=pub.getPixel(x,y);
                        assertEquals(Color.red(v),Color.green(v));assertEquals(Color.red(v),Color.blue(v));
                        assertEquals(expected,Color.red(v),1);assertEquals(expected,Color.red(proof.getPixel(x,y)),1);
                    }
                }finally{pub.recycle();raw.recycle();proof.recycle();}
                assertArrayEquals(before,digest(jpg));
            }
        }finally{ExposureStore.discard(dir);}
    }
    @Test public void tonalPairMatchesBitmapsAndKeepsNeutralReferenceAcrossLooks() throws Exception {
        Context c=isolated();File dir=c.getNoBackupFilesDir();assertTrue(dir.mkdirs());
        File jpeg=new File(dir,"asymmetric-tonal.jpg");
        java.util.List<Bitmap> scratch=new java.util.ArrayList<>();
        try{
            negative(jpeg,6);byte[] original=digest(jpeg);
            Darkroom.Source source=new Darkroom.Source(jpeg);
            Darkroom.Plate plate=source.plate(1280,Darkroom.NEVER);
            Recipe soft=new Recipe(1,1,2,1984),carbon=new Recipe(2,3,1,1984);

            Darkroom.Proof folded=plate.proof(1280,soft,false,Darkroom.NEVER);
            scratch.add(folded.print);assertNull("Folded path never builds the extra raster or bins",folded.tone);
            Darkroom.TonePreview attached=plate.compare(folded.print,Darkroom.NEVER);
            scratch.add(attached.reference);
            assertEquals(32,attached.reference.getWidth());assertEquals(48,attached.reference.getHeight());
            assertHistogram(attached.histogram,attached.reference,folded.print);
            Bitmap raw=BitmapFactory.decodeFile(jpeg.getAbsolutePath(),Darkroom.colors());
            scratch.add(raw);
            for(int y=0;y<attached.reference.getHeight();y++)for(int x=0;x<attached.reference.getWidth();x++){
                // EXIF 6 (90° clockwise). Mapped explicitly here rather than reusing Upright.
                int p=raw.getPixel(y,raw.getHeight()-1-x);
                int v=PapergradeFilm.neutral(Color.red(p),Color.green(p),Color.blue(p));
                assertEquals(0xff000000|v*0x010101,attached.reference.getPixel(x,y));
            }

            Darkroom.Proof combined=plate.proof(1280,soft,true,Darkroom.NEVER);
            scratch.add(combined.print);scratch.add(combined.tone.reference);
            assertTrue("Expanding does not perturb grain or printed bytes",folded.print.sameAs(combined.print));
            assertTrue(attached.reference.sameAs(combined.tone.reference));
            assertHistogram(combined.tone.histogram,combined.tone.reference,combined.print);

            Darkroom.Proof revised=plate.proof(1280,carbon,true,Darkroom.NEVER);
            scratch.add(revised.print);scratch.add(revised.tone.reference);
            assertTrue("A recipe change never changes the JPEG reference",attached.reference.sameAs(revised.tone.reference));
            assertFalse("The actual developed raster changed",folded.print.sameAs(revised.print));
            assertHistogram(revised.tone.histogram,revised.tone.reference,revised.print);
            java.util.concurrent.atomic.AtomicInteger polls=new java.util.concurrent.atomic.AtomicInteger();
            assertThrows(InterruptedIOException.class,()->plate.compare(folded.print,()->polls.incrementAndGet()>=3));
            assertArrayEquals("Optional tonal work is read-only",original,digest(jpeg));
        }finally{
            for(Bitmap b:scratch)if(b!=null)b.recycle();
            ExposureStore.discard(dir);
        }
    }
    private static void assertHistogram(TonalHistogram h,Bitmap neutral,Bitmap print){
        int[] raw=ProofPixels.distribution(neutral),processed=ProofPixels.distribution(print);
        int a=0,b=0;
        for(int i=0;i<32;i++){
            assertEquals("reference display bin "+i,raw[i],h.at(true,i));a+=raw[i];
            assertEquals("current print display bin "+i,processed[i],h.at(false,i));b+=processed[i];
        }
        assertEquals(h.samples,a);assertEquals(h.samples,b);
    }
    @Test public void stripRegionsMatchRealUprightJpegPixelsAndFitCenterShowsDetail() throws Exception {
        Context c=isolated();File dir=c.getNoBackupFilesDir();assertTrue(dir.mkdirs());
        try{
            for(int orientation:new int[]{1,6}){
                boolean turn=orientation==6;
                File jpeg=new File(dir,"edge-detail-"+orientation+".jpg");
                makeStripChart(jpeg,orientation);byte[] before=digest(jpeg);
                Darkroom.Plate plate=new Darkroom.Source(jpeg).plate(1440,Darkroom.NEVER);
                Recipe silver=new Recipe(0,0,0,1984);
                Recipe coloredCoarse=new Recipe(0,2,2,999);
                int darkRegion=turn?3:1,lightRegion=turn?7:9;
                int[][] expected=turn?new int[][]{{225,0,135,90},{0,150,135,90}}:
                        new int[][]{{0,0,90,135},{150,225,90,135}};
                Bitmap raw=BitmapFactory.decodeFile(jpeg.getAbsolutePath(),Darkroom.colors());
                Darkroom.StripProofs whole=plate.strips(0,silver,Darkroom.NEVER);
                Darkroom.StripProofs dark=plate.strips(darkRegion,silver,Darkroom.NEVER);
                Darkroom.StripProofs light=plate.strips(lightRegion,silver,Darkroom.NEVER);
                Darkroom.StripProofs grain=plate.strips(darkRegion,coloredCoarse,Darkroom.NEVER);
                try{
                    assertOrderedPixels(raw,dark,expected[0],turn,silver);
                    assertOrderedPixels(raw,light,expected[1],turn,silver);
                    assertOrderedPixels(raw,grain,expected[0],turn,coloredCoarse);
                    Bitmap fullFit=nativeFitTile(c,whole.cards[0]);Bitmap darkFit=nativeFitTile(c,dark.cards[0]);
                    Bitmap lightFit=nativeFitTile(c,light.cards[0]);
                    try{
                        int darkWhole=tail(fullFit,true),brightWhole=tail(fullFit,false);
                        int darkLocal=tail(darkFit,true),brightLocal=tail(lightFit,false);
                        assertTrue("Whole FIT_CENTER still contains both edge windows",darkWhole>10 && brightWhole>10);
                        assertTrue("Actual local tile makes the dark detail occupy more screen pixels",darkLocal>3*darkWhole);
                        assertTrue("Actual local tile makes the bright detail occupy more screen pixels",brightLocal>3*brightWhole);
                        assertTrue("Letterbox exists in the view but not the local card",fullFit.getPixel(0,0)==0xffdf5171);
                        int first=fitSample(darkFit,dark.cards[0],turn?326-expected[0][0]:15,turn?15:33);
                        int second=fitSample(darkFit,dark.cards[0],turn?326-expected[0][0]:21,turn?21:33);
                        assertTrue("Two actual dark bands survive FIT_CENTER projection",Math.abs(first-second)>=5);
                        System.out.println("Papergrade strip orientation "+orientation+" 63x48: dark "
                                +darkWhole+" → "+darkLocal+", light "+brightWhole+" → "+brightLocal
                                +", adjacent dark bands "+first+" / "+second);
                    }finally{fullFit.recycle();darkFit.recycle();lightFit.recycle();}
                }finally{raw.recycle();whole.recycle();dark.recycle();light.recycle();grain.recycle();}
                assertArrayEquals("Both strip positions leave original JPEG bytes intact",before,digest(jpeg));
            }

            // The last 2x2 corner is one real pixel, not empty or padded.
            Upright tiny=new Upright(2,2,1);
            Darkroom.Plate sample=new Darkroom.Plate(tiny,tiny,new int[]{0xff000000,0xff555555,0xffaaaaaa,0xffffffff});
            Recipe hard=new Recipe(2,0,0,0);
            Darkroom.StripProofs right=sample.strips(9,hard,Darkroom.NEVER);
            try{
                assertEquals(1,right.cards[2].getWidth());assertEquals(1,right.cards[2].getHeight());
                assertEquals(hard.film.pixel(0xffffffff,1,1),right.cards[2].getPixel(0,0));
            }finally{right.recycle();}
        }finally{ExposureStore.discard(dir);}
    }
    private static void makeStripChart(File jpeg,int orientation) throws Exception{
        Bitmap b=Bitmap.createBitmap(240,360,Bitmap.Config.ARGB_8888);int[] row=new int[240];
        try{
            for(int y=0;y<360;y++){
                for(int x=0;x<240;x++){
                    int code=143;
                    if(x>=12 && x<84 && y>=14 && y<68)code=((x-12)/6)%2==0?19:37;
                    if(x>=156 && x<228 && y>=292 && y<346)code=((x-156)/6)%2==0?214:238;
                    row[x]=0xff000000|0x010101*code;
                }
                b.setPixels(row,0,240,0,y,240,1);
            }
            try(FileOutputStream out=new FileOutputStream(jpeg)){assertTrue(b.compress(Bitmap.CompressFormat.JPEG,98,out));}
        }finally{b.recycle();}
        ExifInterface exif=new ExifInterface(jpeg.getAbsolutePath());
        exif.setAttribute(ExifInterface.TAG_ORIENTATION,Integer.toString(orientation));exif.saveAttributes();
    }
    private static void assertOrderedPixels(Bitmap raw,Darkroom.StripProofs set,int[] expected,boolean turn,Recipe look){
        assertArrayEquals(expected,new int[]{set.window.x,set.window.y,set.window.w,set.window.h});
        for(int p=0;p<4;p++){
            Recipe paper=look.change(0,p);Bitmap actual=set.cards[p];
            assertEquals(expected[2],actual.getWidth());assertEquals(expected[3],actual.getHeight());
            for(int y=0;y<actual.getHeight();y++)for(int x=0;x<actual.getWidth();x++){
                int gx=expected[0]+x,gy=expected[1]+y;
                // Independent explicit EXIF 6 map from the decoded JPEG, not StripWindow/Upright.
                int encoded=turn?raw.getPixel(gy,359-gx):raw.getPixel(gx,gy);
                assertEquals(paper.film.pixel(encoded,gx,gy),actual.getPixel(x,y));
            }
        }
    }
    private static Bitmap nativeFitTile(Context c,Bitmap source){
        Bitmap result=Bitmap.createBitmap(63,48,Bitmap.Config.ARGB_8888);
        result.eraseColor(0xffdf5171);
        InstrumentationRegistry.getInstrumentation().runOnMainSync(()->{
            ImageView tile=new ImageView(c);tile.setScaleType(ImageView.ScaleType.FIT_CENTER);
            tile.setImageBitmap(source);
            tile.measure(View.MeasureSpec.makeMeasureSpec(63,View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(48,View.MeasureSpec.EXACTLY));
            tile.layout(0,0,63,48);tile.draw(new Canvas(result));
        });
        return result;
    }
    private static int tail(Bitmap fit,boolean dark){
        int count=0;
        for(int y=0;y<48;y++)for(int x=0;x<63;x++){
            int p=fit.getPixel(x,y),q=p&255;
            if(p==(0xff000000|q*0x010101) && (dark?q<70:q>180))count++;
        }
        return count;
    }
    private static int fitSample(Bitmap fit,Bitmap source,int x,int y){
        float scale=Math.min(63f/source.getWidth(),48f/source.getHeight());
        return fit.getPixel((int)((63-source.getWidth()*scale)*.5f+(x+.5f)*scale),
                (int)((48-source.getHeight()*scale)*.5f+(y+.5f)*scale))&255;
    }
    @Test public void recentUsesCommittedIdentityAndReadOnlyThumbnailWithoutRevivingDeletedPath() throws Exception {
        Context c=isolated();ExposureStore store=new ExposureStore(c);
        Recipe recipe=new Recipe(0,0,0,31);
        ExposureStore.Shot pending=null;
        try {
            ExposureStore.Shot oldStage=store.stage(recipe,1000);negative(oldStage.negative(),6);
            ExposureStore.Shot older=store.commit(oldStage);
            assertTrue(new File(older.dir,"captured.ok").setLastModified(100_000L));
            ExposureStore.Shot newStage=store.stage(recipe,50);negative(newStage.negative(),1);
            ExposureStore.Shot fresh=store.commit(newStage);
            assertTrue(new File(fresh.dir,"captured.ok").setLastModified(200_000L));

            // Unpublished stage with a complete JPEG is not private review inventory.
            pending=store.stage(recipe,5000);negative(pending.negative(),1);
            assertEquals(fresh.id,store.latestCommitted(Darkroom.NEVER).id);
            assertFalse(fresh.thumb().exists());
            Bitmap preview=store.recentThumbnail(fresh,Darkroom.NEVER);
            try {
                assertTrue(Math.max(preview.getWidth(),preview.getHeight())<=288);
                int count=0;for(int n:ProofPixels.distribution(preview))count+=n;assertTrue(count>1);
            }finally{preview.recycle();}
            assertFalse("Optional reader never creates a cache or index on launch",fresh.thumb().exists());

            // An unexpected color cache must not produce a colored fake recent proof or be rewritten.
            negative(fresh.thumb(),1);byte[] malformed=digest(fresh.thumb());
            Bitmap fallback=store.recentThumbnail(fresh,Darkroom.NEVER);
            try {ProofPixels.distribution(fallback);}
            finally{fallback.recycle();}
            assertArrayEquals(malformed,digest(fresh.thumb()));
            store.remove(fresh);
            try{store.recentThumbnail(fresh,Darkroom.NEVER);fail("Deleted thumbnail must not be readable");}
            catch(IOException expected){assertFalse("Old read must not re-create removed folder",fresh.dir.exists());}
            assertEquals(older.id,store.latestCommitted(Darkroom.NEVER).id);
        }finally{
            if(pending!=null)store.abort(pending);
            ExposureStore.discard(c.getNoBackupFilesDir());
        }
    }
    private static Bitmap printPixels(Darkroom.Source src,Recipe r) throws IOException {
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        src.print(out,r,Darkroom.NEVER,p->{});
        return BitmapFactory.decodeByteArray(out.toByteArray(),0,out.size());
    }
    @Test public void restoreAsShotReprintsOriginalPixelsWithoutInventingMissingCaptureSettings() throws Exception {
        Context c=isolated();ExposureStore disk=new ExposureStore(c);
        java.util.List<Bitmap> images=new java.util.ArrayList<>();
        try {
            Recipe original=new Recipe(3,1,2,-42),variant=new Recipe(2,3,1,-42);
            ExposureStore.Shot temp=disk.stage(original,1000);negative(temp.negative(),6);
            ExposureStore.Shot shot=disk.commit(temp);byte[] source=digest(shot.negative());
            File capture=new File(shot.dir,"capture.json");
            byte[] pristine=digest(capture);
            Darkroom.Source decoder=new Darkroom.Source(shot.negative());
            Bitmap before=printPixels(decoder,original);images.add(before);
            disk.remember(shot,variant);
            ExposureStore reopened=new ExposureStore(c);ExposureStore.Shot found=reopened.read(shot.id);
            assertTrue(found.captureKnown);
            Recipe current=reopened.printRecipe(found);assertTrue(current.sameLook(variant));
            Recipe.ShutterRecall recall=new Recipe.ShutterRecall(found.recipe);
            assertNull(recall.target(original));
            assertNull(recall.target(current.reseed(818)));
            Recipe restored=recall.take(current);
            assertTrue(restored.sameLook(original));assertTrue(recall.undoing(restored));
            Bitmap changed=printPixels(decoder,current),after=printPixels(decoder,restored);
            images.add(changed);images.add(after);
            assertFalse("the fixture distinguishes actual developed pixels",before.sameAs(changed));
            assertTrue("the reprint is pixel-identical, including grain",before.sameAs(after));
            reopened.remember(found,restored);
            assertTrue(reopened.printRecipe(found).sameLook(original));
            assertTrue("undo recovers all three working settings and seed",recall.take(restored).sameLook(variant));
            recall.take(current);recall.edited();assertNull(recall.target(original));
            assertArrayEquals(pristine,digest(capture));assertArrayEquals(source,digest(shot.negative()));
            String valid=new String(java.nio.file.Files.readAllBytes(capture.toPath()),java.nio.charset.StandardCharsets.UTF_8);
            for(String key:new String[]{"paper","filter","grain","seed","v"}){
                org.json.JSONObject j=new org.json.JSONObject(valid);
                if(key.equals("seed"))j.put(key,1.1);else j.put(key,99);
                java.nio.file.Files.write(capture.toPath(),j.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8));
                assertFalse("clamped or unsupported metadata not a shutter record: "+key,reopened.read(shot.id).captureKnown);
            }
            assertTrue(capture.delete());
            ExposureStore.Shot legacy=reopened.read(shot.id);
            assertFalse(legacy.captureKnown);assertTrue("damaged capture card still editable",legacy.negative().isFile());
            assertNull(new Recipe.ShutterRecall(null).target(current));assertFalse(capture.exists());
        }finally{
            for(Bitmap b:images)if(b!=null)b.recycle();
            ExposureStore.discard(c.getNoBackupFilesDir());
        }
    }

    @Test public void cancelThenPublishThenRemovePrivateNegative() throws Exception {
        Context c=isolated();ExposureStore s=new ExposureStore(c);PrintPublisher publisher=new PrintPublisher(c);Uri uri=null;
        ContentResolver resolver=c.getContentResolver();Recipe original=new Recipe(0,0,0,452);
        try {
            long tappedAt=1680338465076L;
            ExposureStore.Shot staged=s.stage(original,tappedAt);negative(staged.negative(),6);
            ExposureStore.Shot shot=s.commit(staged);assertFalse(staged.dir.exists());
            assertEquals(shot.id,s.list().get(0).id);
            assertEquals("Persist the original tap time, not the file preparation time",tappedAt,s.read(shot.id).time);
            byte[] before=digest(shot.negative());
            AtomicBoolean cancel=new AtomicBoolean();boolean aborted=false;
            try {publisher.save(shot,original,cancel::get,p->cancel.set(true));}
            catch(InterruptedIOException cancelled){aborted=true;} assertTrue(aborted);
            Recipe variant=new Recipe(2,2,1,original.seed);s.remember(shot,variant);
            ExposureStore reopened=new ExposureStore(c);assertEquals(2,reopened.printRecipe(reopened.read(shot.id)).filter);
            uri=publisher.save(shot,variant,Darkroom.NEVER,p->{});
            assertArrayEquals(before,digest(shot.negative()));
            try(Cursor row=resolver.query(uri,new String[]{MediaStore.Images.Media.IS_PENDING,
                    MediaStore.Images.Media.MIME_TYPE,MediaStore.Images.Media.RELATIVE_PATH},null,null,null)){
                assertNotNull(row);assertTrue(row.moveToFirst());assertEquals(0,row.getInt(0));
                assertEquals("image/png",row.getString(1));assertTrue(row.getString(2).startsWith("Pictures/Papergrade"));
            }
            try(InputStream ex=resolver.openInputStream(uri)){
                assertNotNull(ex);ExifInterface metadata=new ExifInterface(ex);
                assertNull(metadata.getAttribute(ExifInterface.TAG_GPS_LATITUDE));
                assertNull(metadata.getAttribute(ExifInterface.TAG_GPS_LONGITUDE));
            }
            s.remove(shot);assertTrue(s.list().isEmpty());
            try(InputStream in=resolver.openInputStream(uri)){
                Bitmap b=BitmapFactory.decodeStream(in);assertNotNull(b);assertEquals(32,b.getWidth());assertEquals(48,b.getHeight());b.recycle();
            }
        } finally {
            if(uri!=null) resolver.delete(uri,null,null);
            ExposureStore.discard(c.getNoBackupFilesDir());
        }
    }
}
