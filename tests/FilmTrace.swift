import Foundation
@main struct FilmTrace {
    static func main() {
        var data = Data()
        for p in 0..<4 { for f in 0..<4 { for g in 0..<3 {
            for seed: UInt32 in [0x12345678, 0xfffffff1] {
                let film = PapergradeFilm(paper: p, filter: f, grain: g, seed: seed)
                for i in 0..<1536 {
                    let r = (i < 256 ? i : 37*i + 11) & 255
                    let gg = (i < 256 ? i : (17*i) ^ (i >> 2)) & 255
                    let b = (i < 256 ? i : 241-(i*i)+7*(i>>3)) & 255
                    data.append(film.gray(UInt8(r),UInt8(gg),UInt8(b),x: (i*311)%4259, y: (i*151)%3143))
                }
            }
        }}}
        FileHandle.standardOutput.write(data)
    }
}
