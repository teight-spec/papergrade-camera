package studio.papergrade.camera;

import android.graphics.Bitmap;
import android.util.LruCache;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.*;
import java.util.List;
import java.util.concurrent.ExecutorService;

final class ContactAdapter extends BaseAdapter {
    private static final LruCache<String,Bitmap> CACHE=new LruCache<String,Bitmap>(4*1024*1024){
        @Override protected int sizeOf(String key,Bitmap value){return value.getAllocationByteCount();}
    };
    final StudioUi ui;final ExposureStore store;final ExecutorService disk;final List<ExposureStore.Shot> shots;
    final int tile;volatile boolean active=true;
    ContactAdapter(StudioUi ui,ExposureStore store,ExecutorService disk,List<ExposureStore.Shot> shots,int tile) {
        this.ui=ui;this.store=store;this.disk=disk;this.shots=shots;this.tile=tile;
    }
    static void evict(String key){CACHE.remove(key);}
    @Override public int getCount(){return shots.size();}
    @Override public ExposureStore.Shot getItem(int i){return shots.get(i);}
    @Override public long getItemId(int i){return i;}
    static final class Tile {
        final LinearLayout base;final ImageView image;final TextView text;volatile String id;
        Tile(StudioUi ui,int height) {
            base=ui.col();ui.pad(base,5,5);base.setBackgroundColor(0xffe1dfd3);
            image=new ImageView(ui.c);image.setBackgroundColor(0xffc9c7bd);image.setScaleType(ImageView.ScaleType.FIT_CENTER);
            image.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            base.addView(image,ui.p(StudioUi.MATCH,height));text=ui.mono("",12,StudioUi.INK);
            ui.pad(text,2,5);text.setGravity(Gravity.START);base.addView(text);
            base.setTag(this);
        }
    }
    @Override public View getView(int i,View old,ViewGroup parent) {
        Tile t=old==null?new Tile(ui,tile):(Tile)old.getTag();
        ExposureStore.Shot s=getItem(i);
        t.id=s.id;String name=String.format(java.util.Locale.ROOT,"%03d",getCount()-i)+"  /  "+Recipe.PAPERS[s.recipe.paper];
        t.text.setText(name);
        t.base.setContentDescription("底片 "+name+"，"+ui.date(s.time)+"。打开印放台。");
        Bitmap b=CACHE.get(s.id);t.image.setImageBitmap(b);
        if(b==null) disk.execute(()->{
            if(!active || !s.id.equals(t.id))return;
            try {
                Bitmap preview=store.thumbnail(s);CACHE.put(s.id,preview);
                t.image.post(()->{if(active && s.id.equals(t.id))t.image.setImageBitmap(preview);});
            } catch(Exception|OutOfMemoryError error) {
                t.text.post(()->{if(active && s.id.equals(t.id))t.text.setText(name+" · 无缩图");});
            }
        });
        return t.base;
    }
}
