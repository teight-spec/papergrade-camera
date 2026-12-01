package studio.papergrade.camera;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.net.Uri;
import android.os.Environment;
import android.provider.MediaStore;
import java.io.BufferedOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

/** One serialized worker owns this journal. Recover ONLY known and still-unpublished rows. */
final class PrintPublisher {
    private static final String PENDING=MediaStore.Images.Media.IS_PENDING;
    private final ContentResolver resolver;
    private final SharedPreferences journal;
    PrintPublisher(Context c) {
        resolver=c.getContentResolver();
        journal=c.getSharedPreferences("pending-print",Context.MODE_PRIVATE);
    }
    void recover() {
        String previous=journal.getString("uri",null);
        if(previous==null) return;
        Uri uri=Uri.parse(previous);
        if(!ContentResolver.SCHEME_CONTENT.equals(uri.getScheme()) || !MediaStore.AUTHORITY.equals(uri.getAuthority())) {
            journal.edit().remove("uri").commit();return;
        }
        // A crash after publish but before journal cleanup must NEVER delete a finished photo.
        try(Cursor c=resolver.query(uri,new String[]{PENDING},null,null,null)) {
            if(c==null)return;
            if(c.moveToFirst() && c.getInt(0)==1) resolver.delete(uri,null,null);
            journal.edit().remove("uri").commit();
        } catch(RuntimeException ignored) { /* e.g. unavailable removable volume; retry later. */ }
    }
    Uri save(ExposureStore.Shot shot,Recipe recipe,Darkroom.Cancel cancel,Darkroom.Progress progress) throws IOException {
        recover(); // Serialized on the same worker as startup recovery.
        if(journal.contains("uri")) throw new IOException("请确认图片存储空间可用，再试一次");
        Darkroom.check(cancel);
        Darkroom.Source source=new Darkroom.Source(shot.negative());
        Uri collection=MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY);
        String date=new SimpleDateFormat("yyyyMMdd-HHmmss-SSS",Locale.ROOT).format(new Date());
        ContentValues v=new ContentValues();
        v.put(MediaStore.Images.Media.DISPLAY_NAME,"Papergrade-"+date+"-"+shot.id.substring(0,6)+".png");
        v.put(MediaStore.Images.Media.MIME_TYPE,"image/png");
        v.put(MediaStore.Images.Media.RELATIVE_PATH,Environment.DIRECTORY_PICTURES+"/Papergrade");
        v.put(MediaStore.Images.Media.DATE_TAKEN,shot.time);
        v.put(PENDING,1);
        Uri uri=resolver.insert(collection,v);
        if(uri==null) throw new IOException("相册没有提供写入位置");
        boolean published=false;
        try {
            if(!journal.edit().putString("uri",uri.toString()).commit()) throw new IOException("无法记录待写入的照片");
            OutputStream dest=resolver.openOutputStream(uri,"w");
            if(dest==null) throw new IOException("相册无法写入");
            try(BufferedOutputStream out=new BufferedOutputStream(dest,64*1024)) {
                source.print(out,recipe,cancel,progress);
            }
            Darkroom.check(cancel);
            ContentValues ready=new ContentValues();ready.put(PENDING,0);
            if(resolver.update(uri,ready,null,null)!=1) throw new IOException("相册未确认保存");
            published=true;
            journal.edit().remove("uri").commit();
            return uri;
        } finally {
            if(!published) {
                try {
                    resolver.delete(uri,null,null);
                    journal.edit().remove("uri").commit();
                } catch(RuntimeException unavailable){ /* keep journal for recovery */ }
            }
        }
    }
}
