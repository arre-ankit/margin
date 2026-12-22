import AVFoundation
import Foundation
import ImageIO

/// Gets a recording ready to keep: small enough to send, and in a form every browser and phone can play.
public enum Clip {
	public static func isGIF(_ file: URL) -> Bool { start(file).starts(with: Data("GIF8".utf8)) }
	/// A recording or a GIF, rather than a still picture.
	public static func moves(_ file: URL) -> Bool {
		let start = start(file)
		return start.starts(with: Data("GIF8".utf8)) || start.dropFirst(4) == Data("ftyp".utf8)
	}
	private static func start(_ file: URL) -> Data {
		guard let handle = try? FileHandle(forReadingFrom: file) else { return Data() }
		defer { try? handle.close() }
		return (try? handle.read(upToCount: 8)) ?? Data()
	}
	/// The width and height of a picture, moving or not.
	public static func size(ofPicture data: Data) -> [Double]? {
		guard let source = CGImageSourceCreateWithData(data as CFData, nil),
			let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
			let w = all[kCGImagePropertyPixelWidth] as? Double, let h = all[kCGImagePropertyPixelHeight] as? Double
		else { return nil }
		// Phone photos are stored sideways, with a note saying which way is up.
		return (all[kCGImagePropertyOrientation] as? Int ?? 1) > 4 ? [h, w] : [w, h]
	}
	/// A picture no bigger than it needs to be. Small PNGs and JPEGs stay exactly as they are.
	public static func picture(_ data: Data) -> Data? {
		guard let source = CGImageSourceCreateWithData(data as CFData, nil), let size = size(ofPicture: data) else { return nil }
		let kind = CGImageSourceGetType(source) as String?
		if size.max()! <= 3200, data.count < 6_000_000, kind == "public.png" || kind == "public.jpeg" { return data }
		let options: [CFString: Any] = [
			kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2800,
		]
		let out = NSMutableData()
		guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
			let writer = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)
		else { return nil }
		CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
		return CGImageDestinationFinalize(writer) ? out as Data : nil
	}
	public static func size(ofVideo file: URL) async -> [Double]? {
		guard let track = try? await AVURLAsset(url: file).loadTracks(withMediaType: .video).first,
			let (size, turn) = try? await track.load(.naturalSize, .preferredTransform)
		else { return nil }
		let shown = size.applying(turn)
		return [abs(shown.width), abs(shown.height)]
	}
	/// Its first picture, to show what it is.
	public static func still(_ file: URL) async -> CGImage? {
		if isGIF(file) { return CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }
		let maker = AVAssetImageGenerator(asset: AVURLAsset(url: file))
		maker.appliesPreferredTrackTransform = true
		maker.maximumSize = CGSize(width: 900, height: 900)
		return try? await maker.image(at: .zero).image
	}
	/// A smaller MP4 in the temporary folder, or nothing if this isn't a video.
	public static func prepare(_ file: URL) async -> URL? {
		let asset = AVURLAsset(url: file)
		guard (try? await asset.loadTracks(withMediaType: .video).first) != nil,
			let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720)
		else { return nil }
		let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
		export.shouldOptimizeForNetworkUse = true
		if #available(macOS 15, iOS 18, *) { return (try? await export.export(to: out, as: .mp4)) == nil ? nil : out }
		export.outputURL = out
		export.outputFileType = .mp4
		await export.export()
		return export.status == .completed ? out : nil
	}
}
