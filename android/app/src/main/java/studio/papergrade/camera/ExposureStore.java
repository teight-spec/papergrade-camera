package studio.papergrade.camera;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.util.AtomicFile;
import org.json.JSONException;
import org.json.JSONObject;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;

/** Directory publication is a same-volume rename. No filenames or mutable index in shared storage. */
final class ExposureStore {
    private final File root;
    private static final AtomicBoolean SWEPT = new AtomicBoolean();
    ExposureStore(Context c) {root=new File(c.getNoBackupFilesDir(),"exposures-v1");}
    static final class Shot {
        final String id; final File dir; final long time; final Recipe recipe;
        Shot(String id,File dir,long time,Recipe recipe) {this.id=id;this.dir=dir;this.time=time;this.recipe=recipe;}
        File negative(){return new File(dir,"negative.jpg");}
        File thumb(){return new File(dir,"contact.jpg");}
    }
    void init() throws IOException {
        if(!root.isDirectory() && !root.mkdirs()) throw new IOException("无法创建本地底片夹");
        if(!SWEPT.compareAndSet(false,true)) return;
        File[] files=root.listFiles();
        if(files==null) throw new IOException("无法读取本地底片夹");
        for(File f:files) {
            if(f.getName().startsWith(".trash-")) discard(f);
            if(f.getName().startsWith(".writing-")) {
                String id=f.getName().substring(".writing-".length());
                if(valid(id) && new File(f,"captured.ok").isFile()) {
                    File to=new File(root,id);
                    if(!to.exists()) {
                        // If recovery itself fails, retain the marked exposure for a future launch.
                        f.renameTo(to);
                    } else discard(f);
                } else discard(f);
            }
        }
    }
    Shot stage(Recipe recipe) throws IOException {
        init();
        String id=UUID.randomUUID().toString();
        File dir=new File(root,".writing-"+id);
        if(!dir.mkdir()) throw new IOException("无法准备底片");
        Shot s=new Shot(id,dir,System.currentTimeMillis(),recipe);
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
    Shot read(String id) throws IOException {
        if(!valid(id)) throw new IOException("无效底片编号");
        File dir=new File(root,id);
        if(!dir.isDirectory()) throw new IOException("底片不在此设备上");
        try {
            JSONObject j=json(new File(dir,"capture.json"));
            return new Shot(id,dir,j.getLong("time"),recipe(j));
        } catch(IOException|JSONException corrupt) {
            // Keep a damaged entry accessible and deletable; never delete a user's negative on read.
            return new Shot(id,dir,dir.lastModified(),new Recipe(0,0,0,id.hashCode()));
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
        try(InputStream in=safe.openRead()){
            byte[] buf=new byte[1024];
            ByteArrayOutputStream text=new ByteArrayOutputStream();
            int n;
            while((n=in.read(buf))!=-1) {if(text.size()+n>8192) throw new IOException("配方过大");text.write(buf,0,n);}
            return new JSONObject(new String(text.toByteArray(),StandardCharsets.UTF_8));
        }
    }
    private static void writeRecipe(File f,Recipe r,long time) throws IOException {
        JSONObject j=new JSONObject();
        try {j.put("v",1);j.put("time",time);j.put("paper",r.paper);j.put("filter",r.filter);j.put("grain",r.grain);j.put("seed",r.seed);}
        catch(JSONException impossible){throw new IOException(impossible);}
        AtomicFile safe=new AtomicFile(f); FileOutputStream out=safe.startWrite();
        try {out.write(j.toString().getBytes(StandardCharsets.UTF_8));safe.finishWrite(out);}
        catch(IOException failure){safe.failWrite(out);throw failure;}
    }
    Bitmap thumbnail(Shot shot) throws IOException {
        Bitmap cached=BitmapFactory.decodeFile(shot.thumb().getAbsolutePath());
        if(cached!=null) return cached;
        Bitmap b=new Darkroom.Source(shot.negative()).preview(288,shot.recipe,Darkroom.NEVER);
        // Thumbnail loss never damages the original or prevents opening it.
        AtomicFile safe=new AtomicFile(shot.thumb());
        FileOutputStream out=null;
        try {
            out=safe.startWrite();
            if(!b.compress(Bitmap.CompressFormat.JPEG,86,out)) throw new IOException("印样写入失败");
            safe.finishWrite(out);
        } catch(IOException e){if(out!=null)safe.failWrite(out);}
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
