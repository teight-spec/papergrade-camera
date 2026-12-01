package studio.papergrade.camera;

import android.Manifest;
import android.content.pm.PackageManager;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TextView;
import androidx.test.core.app.ActivityScenario;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import org.junit.Test;
import org.junit.runner.RunWith;
import static org.junit.Assert.*;

/** Uses the actual launcher activity and visible controls; does not grant permissions or take a shot. */
@RunWith(AndroidJUnit4.class)
public final class NativeNavigationTest {
    private static View byText(View v,String label){
        if(v instanceof TextView && label.contentEquals(((TextView)v).getText()))return v;
        if(v instanceof ViewGroup)for(int i=0;i<((ViewGroup)v).getChildCount();i++){
            View hit=byText(((ViewGroup)v).getChildAt(i),label);if(hit!=null)return hit;
        }
        return null;
    }
    @Test public void contactSheetIndependentOfCameraPermissionAndBackWorks(){
        try(ActivityScenario<CameraActivity> run=ActivityScenario.launch(CameraActivity.class)){
            run.onActivity(a->{
                View root=a.findViewById(android.R.id.content);
                if(a.checkSelfPermission(Manifest.permission.CAMERA)!=PackageManager.PERMISSION_GRANTED)
                    assertNotNull("Permission overlay does not consume the header",byText(root,"打开取景器"));
                View contact=byText(root,"印样");assertNotNull(contact);assertTrue(contact.isEnabled());
                assertTrue(contact.performClick());
                assertNotNull(byText(root,"接触印样"));
                a.getOnBackPressedDispatcher().onBackPressed();assertNotNull(byText(root,"配方"));
            });
        }
    }
}
