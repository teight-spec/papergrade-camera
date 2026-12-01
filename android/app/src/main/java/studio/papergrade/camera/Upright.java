package studio.papergrade.camera;

/**
 * Maps upright print pixels BACK into encoded JPEG pixels for all eight EXIF orientations.
 * Pixel-centre, integer transform; never mirrors a front camera a second time.
 * rowStart + x*rowStep lets the export loop read an entire rotated band without a second bitmap.
 */
final class Upright {
    final int sw, sh, w, h, orientation;
    Upright(int sourceWidth, int sourceHeight, int orientation) {
        if (sourceWidth <= 0 || sourceHeight <= 0) throw new IllegalArgumentException("Empty image");
        sw=sourceWidth; sh=sourceHeight;
        this.orientation=orientation>=1 && orientation<=8 ? orientation : 1;
        w=this.orientation>=5 ? sh:sw; h=this.orientation>=5 ? sw:sh;
    }
    int sx(int x, int y) {
        switch (orientation) {
            case 2: case 3: return sw-1-x;
            case 5: case 6: return y;
            case 7: case 8: return sw-1-y;
            default: return x;
        }
    }
    int sy(int x, int y) {
        switch (orientation) {
            case 3: case 4: return sh-1-y;
            case 5: case 8: return x;
            case 6: case 7: return sh-1-x;
            default: return y;
        }
    }
    int rowStep(int rawStride) {
        switch (orientation) {
            case 2: case 3: return -1;
            case 5: case 8: return rawStride;
            case 6: case 7: return -rawStride;
            default: return 1;
        }
    }
    static int fromClockwise(int degrees) {
        switch (degrees) { case 90: return 6; case 180: return 3; case 270: return 8; default: return 1; }
    }
}
