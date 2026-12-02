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
    final StudioUi ui;final ExposureStore store;final ExecutorService thumbs;final List<ExposureStore.Shot> shots;
    final int tile;volatile boolean active=true;
    ContactAdapter(StudioUi ui,ExposureStore store,ExecutorService thumbs,List<ExposureStore.Shot> shots,int tile) {
        this.ui=ui;this.store=store;this.thumbs=thumbs;this.shots=shots;this.tile=tile;
    }
    static void evict(String key){CACHE.remove(key);}
    static void evictAll(){CACHE.evictAll();}
    @Override public int getCount(){return shots.size();}
    @Override public ExposureStore.Shot getItem(int i){return shots.get(i);}
    @Override public long getItemId(int i){return i;}
    static final class Tile {
        final LinearLayout base;final ImageView image;final TextView text;volatile String id;
        Tile(StudioUi ui,int height) {
            base=ui.col();ui.pad(base,5,5);
            base.setBackground(ui.focusableSurface(StudioUi.PAPER_CARD,0,3,true,StudioUi.RIPPLE_SUBTLE));
            base.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
            image=new ImageView(ui.c);image.setBackgroundColor(StudioUi.PAPER_WELL);image.setScaleType(ImageView.ScaleType.FIT_CENTER);
            image.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            base.addView(image,ui.p(StudioUi.MATCH,height));text=ui.mono("",12,StudioUi.INK);
            text.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            ui.pad(text,2,5);text.setGravity(Gravity.START);base.addView(text);
            base.setTag(this);
        }
    }
    @Override public View getView(int i,View old,ViewGroup parent) {
        Tile t=old==null?new Tile(ui,tile):(Tile)old.getTag();
        ExposureStore.Shot s=getItem(i);
        t.id=s.id;
        String paper=s.captureKnown?Recipe.PAPERS[s.recipe.paper]:"配方未知";
        String name=String.format(java.util.Locale.ROOT,"%03d",getCount()-i)+"  /  "+paper;
        String stamp=ui.date(s.time);
        t.text.setText(name);
        t.base.setContentDescription("底片 "+name+"，"+stamp+"。打开印放台。");
        Bitmap b=CACHE.get(s.id);t.image.setImageBitmap(b);
        if(b==null) thumbs.execute(()->{
            if(!active || !s.id.equals(t.id))return;
            try {
                Bitmap preview=store.thumbnail(s);CACHE.put(s.id,preview);
                t.image.post(()->{if(active && s.id.equals(t.id))t.image.setImageBitmap(preview);});
            } catch(Exception|OutOfMemoryError error) {
                t.text.post(()->{
                    if(active && s.id.equals(t.id)){
                        t.text.setText(name+" · 无缩图");
                        t.base.setContentDescription("底片 "+name+"，无缩图，"+stamp+"。打开印放台。");
                    }
                });
            }
        });
        return t.base;
    }
}
