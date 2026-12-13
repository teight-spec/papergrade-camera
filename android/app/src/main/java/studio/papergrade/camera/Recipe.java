package studio.papergrade.camera;

/** Identifiers and order are the stable shared/spec/film.json contract. */
final class Recipe {
    static final String[] PAPERS = {"银盐", "雾面", "硬调", "纤维"};
    static final String[] FILTERS = {"全色", "黄镜", "红镜", "绿镜"};
    static final String[] GRAINS = {"无", "细粒", "粗粒"};
    static final String[] PAPER_NOTES = {
        "保留日光里的明暗层次", "抬起暗部，让反差更轻", "压深阴影，拉开形状", "收住亮部，保留纸白"
    };
    final int paper, filter, grain, seed;
    final PapergradeFilm film;
    Recipe(int paper, int filter, int grain, int seed) {
        this.paper = clamp(paper, 3); this.filter = clamp(filter, 3); this.grain = clamp(grain, 2);
        this.seed = seed;
        this.film = new PapergradeFilm(this.paper, this.filter, this.grain, seed);
    }
    static int clamp(int v, int high) { return Math.max(0, Math.min(v, high)); }
    Recipe change(int kind, int choice) {
        return new Recipe(kind==0?choice:paper, kind==1?choice:filter, kind==2?choice:grain, seed);
    }
    Recipe reseed(int nextSeed) { return new Recipe(paper, filter, grain, nextSeed); }
    boolean sameLook(Recipe other) {
        return other!=null && paper==other.paper && filter==other.filter && grain==other.grain && seed==other.seed;
    }
    static final class ShutterRecall {
        final Recipe original;
        private Recipe before;
        ShutterRecall(Recipe original){this.original=original;}
        boolean hasOriginal(){return original!=null;}
        boolean matchesOriginal(Recipe current){return original!=null && original.sameLook(current);}
        Recipe target(Recipe current){
            if(original==null || current==null || current.seed!=original.seed)return null;
            return original.sameLook(current)?before:original;
        }
        boolean undoing(Recipe current){return original!=null && original.sameLook(current) && before!=null;}
        Recipe take(Recipe current){
            Recipe next=target(current);
            if(next!=null)before=undoing(current)?null:current;
            return next;
        }
        void edited(){before=null;}
    }
    int at(int kind) { return kind==0?paper:kind==1?filter:grain; }
    String summary() { return PAPERS[paper]+"  ·  "+FILTERS[filter]+"  ·  "+GRAINS[grain]; }
}
