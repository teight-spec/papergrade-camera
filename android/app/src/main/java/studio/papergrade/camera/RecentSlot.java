package studio.papergrade.camera;

import java.util.function.Function;

/** Main-thread-only recent slot: one exact durable identity plus a revision for async results. */
final class RecentSlot<T> {
    private final Function<T,String> id;
    private T latest;
    private long revision;
    private boolean resolved,reading,failed;
    RecentSlot(Function<T,String> id){this.id=id;}
    T latest(){return latest;}
    long revision(){return revision;}
    boolean resolved(){return resolved;}
    boolean failed(){return failed;}
    boolean needsRead(){return !resolved && !reading;}
    long beginRead(){reading=true;return ++revision;}
    void stopRead(){if(reading){++revision;reading=false;}}
    boolean deliver(long ticket,T found,boolean error){
        if(!reading || ticket!=revision)return false;
        reading=false;resolved=true;failed=error;latest=found;return true;
    }
    void committed(T entry){
        ++revision;reading=false;resolved=true;failed=false;latest=entry;
    }
    boolean removed(String uuid){
        // A pending scan might already have seen the removed UUID, even if we haven't seen it.
        if(!reading && !failed && (latest==null || !uuid.equals(id.apply(latest))))return false;
        ++revision;reading=false;resolved=false;failed=false;latest=null;return true;
    }
    boolean matches(long ticket,String uuid){
        return ticket==revision && latest!=null && uuid.equals(id.apply(latest));
    }
}
