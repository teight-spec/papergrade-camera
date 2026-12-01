package studio.papergrade.camera;

/** Metadata only. The analyzer extends a bound lease; the main thread consumes state changes, not
 * frame-rate events. All times here are monotonic ms except the separately preserved tap date. */
final class FinderLease {
    static final long LIFETIME_MS=1500, NO_DEADLINE=-1L;

    enum State { OPENING, WAITING, READY, STALLED }
    static final class Look {
        final long generation,biasRevision;
        final Recipe recipe;
        final int rotationDegrees;
        final boolean acceptsFrames;
        Look(long generation,Recipe recipe,long biasRevision,int rotationDegrees,boolean acceptsFrames) {
            this.generation=generation;this.recipe=recipe;this.biasRevision=biasRevision;
            this.rotationDegrees=rotationDegrees;this.acceptsFrames=acceptsFrames;
        }
    }
    private static final class Stamp {
        final Look look;
        final long receivedAt;
        Stamp(Look look,long receivedAt){this.look=look;this.receivedAt=receivedAt;}
        long expiresAt(){return receivedAt+LIFETIME_MS;}
        boolean fresh(long now){return now>=receivedAt && now<expiresAt();}
    }
    static final class Tap {
        private final Stamp shown;
        final Recipe recipe;
        final long capturedAt;
        final int shutterRotation;
        private Tap(Stamp shown,long capturedAt,int shutterRotation){
            this.shown=shown;this.recipe=shown.look.recipe;
            this.capturedAt=capturedAt;this.shutterRotation=shutterRotation;
        }
    }
    static final class Status {
        final State state;
        final boolean changed;
        final long nextCheckAt;
        Status(State state,boolean changed,long nextCheckAt){
            this.state=state;this.changed=changed;this.nextCheckAt=nextCheckAt;
        }
    }

    private Look wanted,observedLook;
    private Stamp latest,visible;
    private Tap pending;
    private State observed=State.OPENING;
    private boolean noticePending;

    synchronized void bind(Look look){
        close();
        wanted=look;
    }
    synchronized void close(){
        wanted=null;observedLook=null;latest=null;visible=null;pending=null;
        observed=State.OPENING;noticePending=false;
    }
    synchronized void expect(Look look){
        if(!current(look.generation) || wanted==look)return;
        wanted=look;latest=null;
        // The old matched frame remains on glass briefly. Its original deadline still
        // schedules the cover if this new look does not arrive in time.
    }
    synchronized Look forAnalysis(long generation){
        return current(generation) && wanted.acceptsFrames?wanted:null;
    }
    /** Called only after pixels have been painted to the surface. True requests ONE main wake. */
    synchronized boolean offer(Look look,long receivedAt,long now) {
        if(look==null || look!=wanted || !look.acceptsFrames)return false;
        if(now<receivedAt || now-receivedAt>=LIFETIME_MS
                || (latest!=null && receivedAt<=latest.receivedAt)) return false;
        visible=latest=new Stamp(look,receivedAt);
        if((observed==State.READY && observedLook==look) || noticePending)return false;
        noticePending=true;
        return true;
    }
    synchronized boolean takeNotice(long generation){
        if(!current(generation) || !noticePending)return false;
        noticePending=false;
        return true;
    }
    synchronized boolean hasRendered(long generation){return current(generation) && visible!=null;}
    synchronized Status observe(long generation,long now){
        if(!current(generation))return null;
        State state;
        long next=NO_DEADLINE;
        if(fresh(now)) {state=State.READY;next=latest.expiresAt();}
        else if(visible==null) state=State.OPENING;
        else if(visible.fresh(now)) {state=State.WAITING;next=visible.expiresAt();}
        else state=State.STALLED;
        boolean changed=state!=observed || (state==State.READY && observedLook!=wanted);
        observed=state;observedLook=state==State.READY?wanted:null;
        return new Status(state,changed,next);
    }
    synchronized boolean ready(long generation,long now){return current(generation) && fresh(now);}
    synchronized Tap tap(long generation,long now,long wallDate,int rotation){
        if(pending!=null || !current(generation) || !fresh(now))return null;
        return pending=new Tap(latest,wallDate,rotation);
    }
    synchronized boolean owns(Tap tap){return tap!=null && pending==tap;}
    /** This is the original displayed frame's expiry, not a renewed deadline from a later frame. */
    synchronized boolean canExpose(Tap tap,long now) {
        return owns(tap) && tap.shown.look==wanted && tap.shown.fresh(now) && fresh(now);
    }
    synchronized boolean finish(Tap tap){
        if(!owns(tap))return false;
        pending=null;return true;
    }
    private boolean current(long generation){return wanted!=null && wanted.generation==generation;}
    private boolean fresh(long now){return latest!=null && latest.look==wanted && latest.fresh(now);}
}
