package studio.papergrade.camera;

import org.junit.Test;
import static org.junit.Assert.*;

/** Fake monotonic time/frames; no sleeps, camera hardware, or Android Handler. */
public final class FinderLeaseTest {
    private final FinderLease gate=new FinderLease();
    private final Recipe silver=new Recipe(0,0,0,1984);
    private FinderLease.Look look(long session,Recipe r,long ev,boolean open){
        return new FinderLease.Look(session,r,ev,90,open);
    }
    private void expect(long gen,long now,FinderLease.State state,boolean changed,long deadline){
        FinderLease.Status s=gate.observe(gen,now);
        assertNotNull(s);
        assertEquals(state,s.state);
        assertEquals(changed,s.changed);
        assertEquals(deadline,s.nextCheckAt);
    }
    @Test public void initialOpeningIsNotStallAndRendererDoesNotFreshenAnOldFrame(){
        FinderLease.Look starting=look(1,silver,0,false);
        gate.bind(starting);
        expect(1,99_000,FinderLease.State.OPENING,false,FinderLease.NO_DEADLINE);
        assertFalse(gate.hasRendered(1));
        assertNull(gate.forAnalysis(1));
        assertFalse(gate.offer(starting,99_000,99_010));
        FinderLease.Look lens=look(1,silver,0,true);
        gate.expect(lens);
        assertTrue(gate.forAnalysis(1)==lens);
        assertFalse(gate.offer(lens,100_000,101_500));
        assertFalse(gate.offer(lens,102_000,101_999));
        assertFalse(gate.hasRendered(1));
        assertTrue(gate.offer(lens,102_000,103_400));
        assertTrue(gate.takeNotice(1));
        expect(1,103_400,FinderLease.State.READY,true,103_500);
        assertTrue(gate.ready(1,103_499));
        assertFalse(gate.ready(1,103_500));
        expect(1,103_500,FinderLease.State.STALLED,true,FinderLease.NO_DEADLINE);
    }
    @Test public void coalescesNotificationsAndRecoversUnchangedAfterIndefiniteDrop(){
        FinderLease.Look same=look(7,silver,0,true);
        gate.bind(same);
        assertTrue(gate.offer(same,1000,1010));
        assertFalse("second frame while one UI notice queued",gate.offer(same,1060,1070));
        assertTrue(gate.takeNotice(7));
        assertFalse(gate.takeNotice(7));
        expect(7,1080,FinderLease.State.READY,true,2560);
        for(int frame=1100;frame<=2500;frame+=40){
            assertFalse("normal frame must not dispatch to UI",gate.offer(same,frame,frame+10));
        }
        long latest=2500;
        expect(7,2560,FinderLease.State.READY,false,latest+1500);
        assertTrue(gate.ready(7,latest+1499));
        assertFalse("read-side lease expires before any main callback",gate.ready(7,latest+1500));
        expect(7,latest+1500,FinderLease.State.STALLED,true,FinderLease.NO_DEADLINE);
        expect(7,899_000,FinderLease.State.STALLED,false,FinderLease.NO_DEADLINE);
        assertTrue(gate.offer(same,900_000,900_010));
        assertTrue(gate.takeNotice(7));
        expect(7,900_020,FinderLease.State.READY,true,901_500);
    }
    @Test public void preservesOldVisibleDeadlineButRejectsRecipeBiasAndOrientationMismatches(){
        FinderLease.Look base=look(5,silver,0,true);
        gate.bind(base);
        assertTrue(gate.offer(base,100,100));assertTrue(gate.takeNotice(5));
        expect(5,100,FinderLease.State.READY,true,1600);

        Recipe hard=silver.change(0,2);
        FinderLease.Tap fromSilver=gate.tap(5,120,996600L,0);
        FinderLease.Look edited=look(5,hard,0,true);
        gate.expect(edited);
        assertFalse(gate.canExpose(fromSilver,121));
        assertTrue(gate.finish(fromSilver));
        expect(5,140,FinderLease.State.WAITING,true,1600);
        assertFalse(gate.offer(base,150,150));assertFalse(gate.takeNotice(5));
        expect(5,1600,FinderLease.State.STALLED,true,FinderLease.NO_DEADLINE);
        assertTrue(gate.offer(edited,1900,1910));assertTrue(gate.takeNotice(5));
        expect(5,1920,FinderLease.State.READY,true,3400);

        FinderLease.Look adjusting=look(5,hard,1,false);
        gate.expect(adjusting);
        assertNull(gate.forAnalysis(5));assertFalse(gate.ready(5,1950));
        assertFalse(gate.offer(adjusting,1960,1960));
        assertFalse(gate.offer(edited,1970,1970)); // EV commanded from the same paper.
        FinderLease.Look confirmed=look(5,hard,2,true);
        gate.expect(confirmed);
        assertEquals(2,gate.forAnalysis(5).biasRevision);
        assertFalse(gate.offer(edited,2000,2000));assertFalse(gate.offer(adjusting,2001,2001));
        assertTrue(gate.offer(confirmed,2002,2002));assertTrue(gate.takeNotice(5));
        expect(5,2003,FinderLease.State.READY,true,3502); // UI updates even if renewal outran the WAITING poll.

        FinderLease.Look newPose=new FinderLease.Look(5,hard,2,270,true);
        gate.expect(newPose);
        assertFalse(gate.offer(confirmed,2010,2010));assertEquals(270,gate.forAnalysis(5).rotationDegrees);
        assertTrue(gate.offer(newPose,2012,2012));assertTrue(gate.takeNotice(5));
        expect(5,2013,FinderLease.State.READY,true,3512);
    }
    @Test public void asynchronousPreparationCannotRenewTheActualTapFrameOrItsDate(){
        FinderLease.Look first=look(9,silver,4,true);
        gate.bind(first);
        assertTrue(gate.offer(first,1000,1100));assertTrue(gate.takeNotice(9));
        expect(9,1100,FinderLease.State.READY,true,2500);
        long tapDate=1780000063091L;
        FinderLease.Tap tap=gate.tap(9,1200,tapDate,3);
        assertNotNull(tap);assertSame(silver,tap.recipe);
        assertEquals(tapDate,tap.capturedAt);assertEquals(3,tap.shutterRotation);
        assertNull(gate.tap(9,1210,tapDate+1000,0)); // Double tap does not create another ticket.
        assertTrue(gate.canExpose(tap,2499));
        assertFalse(gate.offer(first,2520,2530)); // New matching pixels extend UI, not the original shutter request.
        assertTrue(gate.ready(9,2530));assertFalse(gate.canExpose(tap,2530));
        assertTrue(gate.finish(tap));assertFalse(gate.finish(tap));
        FinderLease.Tap retry=gate.tap(9,2540,tapDate+2000,1);
        assertNotNull(retry);assertTrue(gate.canExpose(retry,2550));
        assertEquals(tapDate+2000,retry.capturedAt);
    }
    @Test public void callbacksAndTimersFromOldBindingNeverAffectReplacement(){
        FinderLease.Look old=look(4,silver,0,true);
        gate.bind(old);
        assertTrue(gate.offer(old,100,100));
        FinderLease.Tap oldTap=gate.tap(4,101,8812,0);
        assertNotNull(oldTap);
        gate.close();
        assertNull(gate.observe(4,102));assertFalse(gate.takeNotice(4));assertFalse(gate.owns(oldTap));

        FinderLease.Look newOne=look(8,silver,0,true);
        gate.bind(newOne);
        assertNull(gate.forAnalysis(4));
        assertFalse(gate.offer(old,210,210));
        assertTrue(gate.offer(newOne,220,220));
        FinderLease.Tap newTap=gate.tap(8,225,8940,1);
        assertNotNull(newTap);
        assertFalse(gate.takeNotice(4)); // Old posted notice cannot swallow the new notice.
        assertNull(gate.observe(4,1600)); // Old expiry has no effect either.
        assertTrue(gate.takeNotice(8));
        assertFalse(gate.canExpose(oldTap,230));
        assertFalse("late JPEG completion cannot unlock the new shutter or deliver UI",gate.finish(oldTap));
        assertTrue(gate.owns(newTap));assertTrue(gate.canExpose(newTap,230));
        expect(8,230,FinderLease.State.READY,true,1720);
        assertTrue(gate.finish(newTap));assertFalse(gate.finish(newTap));
    }
}
