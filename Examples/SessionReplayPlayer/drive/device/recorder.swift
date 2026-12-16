import Foundation
import CoreMediaIO
import AVFoundation

// usage: recorder <out.mp4> [device-name-substring]
// Records an iOS device's screen over USB; prints {"first_frame_epoch_ms":...} to stdout; stops on SIGINT/SIGTERM.
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let want = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""
var prop = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyAllowScreenCaptureDevices),
                                     mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                     mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
var allow: UInt32 = 1
CMIOObjectSetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &prop, 0, nil, UInt32(MemoryLayout<UInt32>.size), &allow)

func findDevice() -> AVCaptureDevice? {
    let types: [AVCaptureDevice.DeviceType] = [.external]
    for media in [AVMediaType.muxed, .video] {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: media, position: .unspecified).devices
        if let d = found.first(where: { $0.modelID.contains("iOS") && (want.isEmpty || $0.localizedName.contains(want) || $0.uniqueID.contains(want)) }) { return d }
    }
    return nil
}
var device: AVCaptureDevice?
for _ in 0..<30 { device = findDevice(); if device != nil { break }; Thread.sleep(forTimeInterval: 0.5) }
guard let device else { FileHandle.standardError.write("no iOS screen device\n".data(using: .utf8)!); exit(3) }
FileHandle.standardError.write("device \(device.localizedName) \(device.uniqueID)\n".data(using: .utf8)!)

try? FileManager.default.removeItem(at: out)
final class Sink: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var writer: AVAssetWriter?
    var input: AVAssetWriterInput?
    var started = false
    var frames = 0
    let url: URL
    init(url: URL) { self.url = url }
    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let fd = CMSampleBufferGetFormatDescription(sb) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        if writer == nil {
            let dims = CMVideoFormatDescriptionGetDimensions(fd)
            let w = try! AVAssetWriter(outputURL: url, fileType: .mp4)
            let settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(dims.width), AVVideoHeightKey: Int(dims.height),
                                           AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000, AVVideoExpectedSourceFrameRateKey: 60]]
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            i.expectsMediaDataInRealTime = true
            w.add(i); w.startWriting(); w.startSession(atSourceTime: pts)
            writer = w; input = i
            let host = CMClockGetTime(CMClockGetHostTimeClock())
            let ageMs = CMTimeGetSeconds(CMTimeSubtract(host, pts)) * 1000
            let epoch = Date().timeIntervalSince1970 * 1000 - ageMs
            print("{\"first_frame_epoch_ms\": \(Int64(epoch)), \"width\": \(dims.width), \"height\": \(dims.height)}")
            fflush(stdout)
        }
        if input!.isReadyForMoreMediaData { input!.append(sb); frames += 1 }
    }
    func finish() {
        let sem = DispatchSemaphore(value: 0)
        input?.markAsFinished()
        writer?.finishWriting { sem.signal() }
        _ = sem.wait(timeout: .now() + 20)
        FileHandle.standardError.write("frames \(frames)\n".data(using: .utf8)!)
    }
}
let session = AVCaptureSession()
let inputDevice = try AVCaptureDeviceInput(device: device)
session.addInput(inputDevice)
let output = AVCaptureVideoDataOutput()
output.alwaysDiscardsLateVideoFrames = false
let sink = Sink(url: out)
let queue = DispatchQueue(label: "rec")
output.setSampleBufferDelegate(sink, queue: queue)
session.addOutput(output)
session.startRunning()
let stop: @convention(c) (Int32) -> Void = { _ in }
signal(SIGINT, SIG_IGN); signal(SIGTERM, SIG_IGN)
let sources = [SIGINT, SIGTERM].map { sig -> DispatchSourceSignal in
    let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    s.setEventHandler {
        session.stopRunning()
        queue.sync { sink.finish() }
        exit(0)
    }
    s.resume(); return s
}
_ = sources; _ = stop
dispatchMain()
