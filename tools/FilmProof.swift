// An optical bench, not a camera implementation. Feed it a known sRGB or tagged negative.
// Rows = neutral / yellow / red / green; columns = silver / mist / carbon / fibre.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum BenchError: Error { case arguments, image, context, write }
@main struct Proof {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            FileHandle.standardError.write(Data("Usage: film-proof SOURCE OUTPUT.png\n".utf8))
            throw BenchError.arguments
        }
        let src = URL(fileURLWithPath: CommandLine.arguments[1]), dst = URL(fileURLWithPath: CommandLine.arguments[2])
        let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                       kCGImageSourceCreateThumbnailWithTransform:true,
                       kCGImageSourceThumbnailMaxPixelSize:256] as CFDictionary
        guard let file=CGImageSourceCreateWithURL(src as CFURL,nil),
              let img=CGImageSourceCreateThumbnailAtIndex(file,0,options),
              let color=CGColorSpace(name: CGColorSpace.sRGB) else { throw BenchError.image }
        let w=img.width,h=img.height
        let fmt=CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        var pixels=[UInt8](repeating:0,count:w*h*4)
        try pixels.withUnsafeMutableBytes { ptr in
            guard let context=CGContext(data:ptr.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:color,bitmapInfo:fmt) else {throw BenchError.context}
            context.draw(img,in:CGRect(x:0,y:0,width:w,height:h))
        }
        let border=4, ww=w*4+border*5,hh=h*4+border*5
        var result=[UInt8](repeating:26,count:ww*hh*4)
        for filter in 0..<4 {
            for paper in 0..<4 {
                let film=PapergradeFilm(paper:paper,filter:filter,grain:0,seed:0xEA51)
                var hist=[Int](repeating:0,count:256)
                for y in 0..<h {for x in 0..<w {
                    let i=(y*w+x)*4, gray=film.gray(pixels[i],pixels[i+1],pixels[i+2],x:x,y:y)
                    let j=4*((border+(h+border)*filter+y)*ww+border+(w+border)*paper+x)
                    result[j]=gray;result[j+1]=gray;result[j+2]=gray;result[j+3]=255
                    hist[Int(gray)]+=1
                }}
                let mean=zip(0...,hist).reduce(0){$0+$1.0*$1.1} / (w*h)
                print("filter=\(filter) paper=\(paper) mean8=\(mean) clipped0=\(hist[0]) clipped255=\(hist[255]) n=\(w*h)")
            }
        }
        try result.withUnsafeMutableBytes { ptr in
            guard let context=CGContext(data:ptr.baseAddress,width:ww,height:hh,bitsPerComponent:8,bytesPerRow:ww*4,space:color,bitmapInfo:fmt),
                  let out=context.makeImage(), let sink=CGImageDestinationCreateWithURL(dst as CFURL,UTType.png.identifier as CFString,1,nil) else {throw BenchError.context}
            CGImageDestinationAddImage(sink,out,nil)
            if !CGImageDestinationFinalize(sink) {throw BenchError.write}
        }
    }
}
