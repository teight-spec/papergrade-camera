package studio.papergrade.camera;

import android.content.*;
import android.database.Cursor;
import android.graphics.*;
import android.media.ExifInterface;
import android.net.Uri;
import android.provider.MediaStore;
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
