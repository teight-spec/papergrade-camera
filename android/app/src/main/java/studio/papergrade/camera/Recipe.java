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
    int at(int kind) { return kind==0?paper:kind==1?filter:grain; }
    String summary() { return PAPERS[paper]+"  ·  "+FILTERS[filter]+"  ·  "+GRAINS[grain]; }
}
