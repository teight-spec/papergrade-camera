package studio.papergrade.camera;

import org.junit.Test;
import static org.junit.Assert.*;

public final class RecentSlotTest {
    private final RecentSlot<String> slot=new RecentSlot<>(id->id);
    @Test public void durablePublicationWinsOverOlderColdScanRasterAndOpenRequest(){
        long cold=slot.beginRead();
        assertNull(slot.latest());assertFalse(slot.resolved());
        slot.committed("first");
        long first=slot.revision();assertTrue(slot.matches(first,"first"));
        slot.committed("second");
        assertFalse(slot.deliver(cold,"older",false));
        assertFalse(slot.matches(first,"first"));
        assertFalse(slot.matches(first,"second"));
        assertTrue(slot.matches(slot.revision(),"second"));
        assertEquals("second",slot.latest());
    }
    @Test public void wrongDeletionAndOldBackgroundDeliveryCannotChangeAnotherVisibleId(){
        slot.committed("older");
        long old=slot.revision();assertFalse(slot.removed("not-the-displayed-id"));
        assertTrue(slot.matches(old,"older"));
        assertTrue(slot.removed("older"));assertNull(slot.latest());
        long abandoned=slot.beginRead();
        slot.stopRead();assertTrue(slot.needsRead());
        long resumed=slot.beginRead();
        assertFalse(slot.deliver(abandoned,"deleted",false));
        assertTrue(slot.removed("maybe-seen-during-read"));
        assertFalse(slot.deliver(resumed,"maybe-seen-during-read",false));
        long again=slot.beginRead();
        assertTrue(slot.deliver(again,"another-real-id",false));
        assertEquals("another-real-id",slot.latest());
    }
    @Test public void unresolvedKnownEmptyAndReadFailureAreDistinct(){
        assertFalse(slot.resolved());assertFalse(slot.failed());assertTrue(slot.needsRead());
        assertTrue(slot.deliver(slot.beginRead(),null,true));
        assertTrue(slot.resolved());assertTrue(slot.failed());assertNull(slot.latest());
        RecentSlot<String> empty=new RecentSlot<>(id->id);
        assertTrue(empty.deliver(empty.beginRead(),null,false));
        assertTrue(empty.resolved());assertFalse(empty.failed());assertNull(empty.latest());
    }
}
