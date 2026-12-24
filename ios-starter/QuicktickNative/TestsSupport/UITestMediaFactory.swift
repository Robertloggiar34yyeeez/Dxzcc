#if DEBUG
import Foundation
import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

actor UITestMediaFactory {
    static let shared = UITestMediaFactory()
    func posts(sort: String) async throws -> [Post] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("QuicktickMediaFixture", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A checked-in H.264/AAC clip exercises real AVPlayer decoding without
        // depending on a simulator video encoder or leaving partial MP4 files
        // behind when a previous test launch is terminated.
        guard let clip = Bundle.main.url(forResource: "UITestClip", withExtension: "mp4") else {
            throw APIError.server("UI test video resource is missing")
        }
        let image = folder.appendingPathComponent("comic.jpg")
        if !FileManager.default.fileExists(atPath: image.path), let context = CGContext(data: nil,width: 320,height: 1600,bitsPerComponent: 8,bytesPerRow: 0,space: CGColorSpaceCreateDeviceRGB(),bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.setFillColor(CGColor(red: 0.12,green: 0.16,blue: 0.3,alpha: 1));context.fill(CGRect(x: 0,y: 0,width: 320,height: 1600))
            if let cg = context.makeImage(), let destination = CGImageDestinationCreateWithURL(image as CFURL, UTType.jpeg.identifier as CFString,1,nil) { CGImageDestinationAddImage(destination,cg,nil);CGImageDestinationFinalize(destination) }
        }
        let recommended = sort == "recommended"
        let prefix = recommended ? "test" : "home"
        var video = Post(key: "\(prefix):video",id: "1",provider: "Rule34",tags: ["test_tag"],mediaUrl: clip.absoluteString,thumbUrl: image.absoluteString,type: "video");video.width=320;video.height=180
        var comic = Post(key: "\(prefix):image",id: "2",provider: "Rule34",tags: ["still_tag"],mediaUrl: image.absoluteString,type: "image");comic.width=320;comic.height=1600
        var next = Post(key:"\(prefix):next",id:"3",provider:video.provider,tags:video.tags,mediaUrl:video.mediaUrl,thumbUrl:video.thumbUrl,type:"video");next.width=320;next.height=180
        var result = [video,comic,next]
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-preview-video") {
            // An entirely local image plus the existing checked-in video.
            // The production attachment resolver receives the actual sibling.
            var cover = Post(key: "pawchive:fanbox:fixture:preview:0", id: "preview",
                             provider: "pawchive", tags: ["fixture"], mediaUrl: image.absoluteString,
                             thumbUrl: image.absoluteString, type: "image")
            cover.width = 320; cover.height = 180
            cover.caption = "Attachment preview fixture"
            cover.attachmentSummaries = [PostAttachmentSummary(id: "pawchive:fanbox:fixture:preview:1",
                name: "fixture.mp4", kind: "video", mediaURL: clip.absoluteString)]
            result.insert(cover, at: 0)
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-download-gif") {
            let gif = folder.appendingPathComponent("loop.gif")
            if let context = CGContext(data: nil, width: 160, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
               let destination = CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, 2, nil) {
                CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
                for value in [CGFloat(0.2), CGFloat(0.8)] {
                    context.setFillColor(CGColor(red: value, green: 0.4, blue: 0.7, alpha: 1))
                    context.fill(CGRect(x: 0, y: 0, width: 160, height: 120))
                    if let frame = context.makeImage() { CGImageDestinationAddImage(destination, frame,
                        [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.15]] as CFDictionary) }
                }
                CGImageDestinationFinalize(destination)
            }
            result.append(Post(key: "\(prefix):gif", id: "4", provider: "Rule34", mediaUrl: gif.absoluteString, type: "gif"))
        }
        return result
    }
}
#endif
