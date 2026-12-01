package studio.papergrade.camera;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.util.AtomicFile;
import org.json.JSONException;
import org.json.JSONObject;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Locale;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;

/** Directory publication is a same-volume rename. No filenames or mutable index in shared storage. */
final class ExposureStore {
    static final int THUMB_EDGE=288;
    private final File root;
    private static final AtomicBoolean SWEPT = new AtomicBoolean();
    ExposureStore(Context c) {root=new File(c.getNoBackupFilesDir(),"exposures-v1");}
    static final class Shot {
        final String id; final File dir; final long time; final Recipe recipe; final boolean captureKnown;
        Shot(String id,File dir,long time,Recipe recipe) {this(id,dir,time,recipe,true);}
        private Shot(String id,File dir,long time,Recipe recipe,boolean captureKnown) {
            this.id=id;this.dir=dir;this.time=time;this.recipe=recipe;this.captureKnown=captureKnown;
        }
        String shortId(){return id.substring(0,6).toUpperCase(Locale.ROOT);}
        File negative(){return new File(dir,"negative.jpg");}
        File thumb(){return new File(dir,"contact.jpg");}
    }
    void init() throws IOException {
        if(!root.isDirectory() && !root.mkdirs()) throw new IOException("无法创建本地底片夹");
        if(!SWEPT.compareAndSet(false,true)) return;
        try(DirectoryStream<Path> paths=Files.newDirectoryStream(root.toPath())){
            for(Path entry:paths) {
                File f=entry.toFile();String name=f.getName();
                if(name.startsWith(".trash-"))discard(f);
                if(name.startsWith(".writing-")){
                    String id=name.substring(".writing-".length());
                    if(valid(id) && new File(f,"captured.ok").isFile()){
                        File to=new File(root,id);
                        // If recovery fails, retain the marked exposure for a future launch.
                        if(!to.exists())f.renameTo(to);else discard(f);
                    }else discard(f);
                }
            }
        }
    }
    Shot stage(Recipe recipe,long tappedAt) throws IOException {
        init();
        String id=UUID.randomUUID().toString();
        File dir=new File(root,".writing-"+id);
        if(!dir.mkdir()) throw new IOException("无法准备底片");
        Shot s=new Shot(id,dir,tappedAt,recipe);
        try {writeRecipe(new File(dir,"capture.json"),recipe,s.time);}
        catch(IOException failed){discard(dir); throw failed;}
        return s;
    }
    Shot commit(Shot stage) throws IOException {
        // Do not manufacture a successful exposure from an empty/failed camera callback.
        new Darkroom.Source(stage.negative());
        try(RandomAccessFile image=new RandomAccessFile(stage.negative(),"rw")){image.getFD().sync();}
        try(FileOutputStream marker=new FileOutputStream(new File(stage.dir,"captured.ok"))){
            marker.write(1); marker.getFD().sync();
        }
        File dir=new File(root,stage.id);
        if(dir.exists() || !stage.dir.renameTo(dir)) throw new IOException("底片未能加入接触印样");
        return new Shot(stage.id,dir,stage.time,stage.recipe);
    }
    /** Keep a fully-shot but not-yet-published negative for recovery, remove only incomplete shots. */
    void abort(Shot stage) {if(!new File(stage.dir,"captured.ok").isFile()) discard(stage.dir);}
    List<Shot> list() throws IOException {
        init();
        File[] files=root.listFiles();
        if(files==null) throw new IOException("无法读取本地底片夹");
        List<Shot> all=new ArrayList<>();
        for(File f:files) if(valid(f.getName()) && f.isDirectory()) all.add(read(f.getName()));
        all.sort(Comparator.comparingLong((Shot s)->s.time).reversed().thenComparing(s->s.id));
        return all;
    }
    /** Run only after the serial init/recovery barrier. Stream names in constant memory, inspect
     * metadata, and instantiate one recipe. Never decode/write an image or sort a whole gallery. */
    Shot latestCommitted(Darkroom.Cancel cancel) throws IOException {
        String winner=null;
        long published=Long.MIN_VALUE,tapped=Long.MIN_VALUE;
        try(DirectoryStream<Path> paths=Files.newDirectoryStream(root.toPath())){
            for(Path entry:paths){
                Darkroom.check(cancel);
                File candidate=entry.toFile();
                String id=candidate.getName();
                if(!valid(id) || !candidate.isDirectory())continue;
                File jpeg=new File(candidate,"negative.jpg");
                if(!jpeg.isFile() || jpeg.length()==0)continue;
                File marker=new File(candidate,"captured.ok");
                boolean marked=marker.isFile();
                long order=marked?marker.lastModified():Long.MIN_VALUE;
                if(marked && winner!=null && order<published)continue;
                long date;
                try{date=readOnlyJson(new File(candidate,"capture.json")).getLong("time");}
                catch(IOException|JSONException damagedRecipe){date=jpeg.lastModified();}
                if(!marked)order=date;
                if(winner==null || order>published || (order==published &&
                        (date>tapped || (date==tapped && id.compareTo(winner)<0)))){
                    winner=id;published=order;tapped=date;
                }
            }
        }
        Darkroom.check(cancel);
        return winner==null?null:read(winner,true);
    }
    Shot read(String id) throws IOException {return read(id,false);}
    private Shot read(String id,boolean strictlyReadOnly) throws IOException {
        if(!valid(id)) throw new IOException("无效底片编号");
        File dir=new File(root,id);
        if(!dir.isDirectory()) throw new IOException("底片不在此设备上");
        try {
            File meta=new File(dir,"capture.json");
            JSONObject j=strictlyReadOnly?readOnlyJson(meta):json(meta);
            Recipe r=recipe(j);
            // The forgiving recovery look is useful for damaged captures, but never present
            // a clamped/fabricated value as a known shutter setting. Old valid v1s still work.
            boolean recorded=Integer.valueOf(1).equals(j.opt("v")) && Integer.valueOf(r.paper).equals(j.opt("paper"))
                && Integer.valueOf(r.filter).equals(j.opt("filter")) && Integer.valueOf(r.grain).equals(j.opt("grain"))
                && Integer.valueOf(r.seed).equals(j.opt("seed"));
            return new Shot(id,dir,j.getLong("time"),r,recorded);
        } catch(IOException|JSONException corrupt) {
            // Keep a damaged entry accessible and deletable; never delete a user's negative on read.
            return new Shot(id,dir,dir.lastModified(),new Recipe(0,0,0,id.hashCode()),false);
        }
    }
    Recipe printRecipe(Shot shot) {
        try {
            JSONObject j=json(new File(shot.dir,"print.json"));
            return new Recipe(j.getInt("paper"),j.getInt("filter"),j.getInt("grain"),shot.recipe.seed);
        } catch(IOException|JSONException noSavedPrint){return shot.recipe;}
    }
    void remember(Shot shot,Recipe recipe) throws IOException {
        writeRecipe(new File(shot.dir,"print.json"),recipe,shot.time);
    }
    private static Recipe recipe(JSONObject j) throws JSONException {
        return new Recipe(j.getInt("paper"),j.getInt("filter"),j.getInt("grain"),j.getInt("seed"));
    }
    private static JSONObject json(File f) throws IOException,JSONException {
        AtomicFile safe=new AtomicFile(f);
        try(InputStream in=safe.openRead()){return jsonBytes(in);}
    }
    private static JSONObject readOnlyJson(File f) throws IOException,JSONException {
        // AtomicFile.openRead may repair legacy .bak/.new names. The optional reader never writes.
        try(InputStream in=new FileInputStream(f)){return jsonBytes(in);}
    }
    private static JSONObject jsonBytes(InputStream in) throws IOException,JSONException {
        byte[] buf=new byte[1024];ByteArrayOutputStream text=new ByteArrayOutputStream();int n;
        while((n=in.read(buf))!=-1){
            if(text.size()+n>8192)throw new IOException("配方过大");
            text.write(buf,0,n);
        }
        return new JSONObject(new String(text.toByteArray(),StandardCharsets.UTF_8));
    }
    private static void writeRecipe(File f,Recipe r,long time) throws IOException {
        JSONObject j=new JSONObject();
        try {j.put("v",1);j.put("time",time);j.put("paper",r.paper);j.put("filter",r.filter);j.put("grain",r.grain);j.put("seed",r.seed);}
        catch(JSONException impossible){throw new IOException(impossible);}
        AtomicFile safe=new AtomicFile(f); FileOutputStream out=safe.startWrite();
        try {out.write(j.toString().getBytes(StandardCharsets.UTF_8));safe.finishWrite(out);}
        catch(IOException failure){safe.failWrite(out);throw failure;}
    }
    /** Optional camera recent reader: bounded, and does not write/recreate paths while a delete
     * is running on the archive queue. A missing/bad old cache falls back to a bounded real proof. */
    Bitmap recentThumbnail(Shot shot,Darkroom.Cancel cancel) throws IOException {
        Darkroom.check(cancel);
        Bitmap cached=cachedThumbnail(shot);
        if(cached!=null){
            try{Darkroom.check(cancel);return cached;}
            catch(InterruptedIOException interrupted){cached.recycle();throw interrupted;}
        }
        return new Darkroom.Source(shot.negative()).preview(THUMB_EDGE,shot.recipe,cancel);
    }
    private Bitmap cachedThumbnail(Shot shot) {
        String path=shot.thumb().getAbsolutePath();
        BitmapFactory.Options bounds=new BitmapFactory.Options();bounds.inJustDecodeBounds=true;
        BitmapFactory.decodeFile(path,bounds);
        if(!"image/jpeg".equals(bounds.outMimeType) || bounds.outWidth<=0 || bounds.outHeight<=0
                || Math.max(bounds.outWidth,bounds.outHeight)>THUMB_EDGE)return null;
        Bitmap image=BitmapFactory.decodeFile(path,Darkroom.colors());
        if(image==null)return null;
        int w=image.getWidth(),h=image.getHeight();
        if(Math.max(w,h)>THUMB_EDGE){image.recycle();return null;}
        int[] row=new int[w];
        for(int y=0;y<h;y++){
            image.getPixels(row,0,w,0,y,w,1);
            for(int p:row)if(p!=(0xff000000|(p&255)*0x010101)){
                image.recycle();return null;
            }
        }
        return image;
    }
    Bitmap thumbnail(Shot shot) throws IOException {
        Bitmap cached=cachedThumbnail(shot);
        if(cached!=null)return cached;
        Bitmap b=new Darkroom.Source(shot.negative()).preview(THUMB_EDGE,shot.recipe,Darkroom.NEVER);
        // Only the serial archive caller writes the existing optional contact cache.
        AtomicFile safe=new AtomicFile(shot.thumb());
        FileOutputStream out=null;
        try {
            out=safe.startWrite();
            if(!b.compress(Bitmap.CompressFormat.JPEG,86,out))throw new IOException("印样写入失败");
            safe.finishWrite(out);
        }catch(IOException e){if(out!=null)safe.failWrite(out);}
        return b;
    }
    void remove(Shot shot) throws IOException {
        File trash=new File(root,".trash-"+shot.id);
        if(trash.exists() || !shot.dir.renameTo(trash)) throw new IOException("无法移除这张底片");
        discard(trash); // If an unlink is interrupted, init() completes it on next process launch.
    }
    private static boolean valid(String id){return id!=null && id.matches("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");}
    static void discard(File path) {
        File[] children=path.isDirectory()?path.listFiles():null;
        if(children!=null) for(File kid:children) discard(kid);
        path.delete();
    }
}
