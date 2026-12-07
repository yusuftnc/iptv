import Foundation
import Flutter
import MobileVLCKit
import UIKit


public class VLCViewController: NSObject, FlutterPlatformView {
    
    var hostedView: UIView
    var vlcMediaPlayer: VLCMediaPlayer
    var mediaEventChannel: FlutterEventChannel
    let mediaEventChannelHandler: VLCPlayerEventStreamHandler
    var rendererEventChannel: FlutterEventChannel
    let rendererEventChannelHandler: VLCRendererEventStreamHandler
    var rendererdiscoverers: [VLCRendererDiscoverer] = [VLCRendererDiscoverer]()
    
    public func view() -> UIView {
        return hostedView
    }
    
    init(frame: CGRect, viewId: Int64, messenger:FlutterBinaryMessenger) {
        
        let mediaEventChannel = FlutterEventChannel(
            name: "flutter_video_plugin/getVideoEvents_\(viewId)",
            binaryMessenger: messenger
        )
        let rendererEventChannel = FlutterEventChannel(
            name: "flutter_video_plugin/getRendererEvents_\(viewId)",
            binaryMessenger: messenger
        )
        
        self.hostedView = UIView(frame: frame)
        self.vlcMediaPlayer = VLCMediaPlayer()
        #if DEBUG
        // Teşhis: TV'ye aktarmadaki donmalar (chromecast sout) yalnız libvlc logunda görünür.
        // VLCConsoleLogger stderr'e yazar, flutter run onu göstermez; NSLog'a köprüle.
        self.vlcMediaPlayer.libraryInstance.loggers = [VlcDebugNSLogger()]
        #endif
        self.mediaEventChannel = mediaEventChannel
        self.mediaEventChannelHandler = VLCPlayerEventStreamHandler()
        self.rendererEventChannel = rendererEventChannel
        self.rendererEventChannelHandler = VLCRendererEventStreamHandler()
        //
        self.mediaEventChannel.setStreamHandler(mediaEventChannelHandler)
        self.rendererEventChannel.setStreamHandler(rendererEventChannelHandler)
        self.vlcMediaPlayer.drawable = self.hostedView
        self.vlcMediaPlayer.delegate = self.mediaEventChannelHandler
    }
    
    public func play() {
        self.vlcMediaPlayer.play()
    }
    
    public func pause() {
        
        self.vlcMediaPlayer.pause()
    }
    
    public func stop() {
        
        self.vlcMediaPlayer.stop()
    }
    
    public func isPlaying() -> NSNumber?{
        
        return self.vlcMediaPlayer.isPlaying as NSNumber
    }
    
    public func isSeekable() -> NSNumber? {
        
        return self.vlcMediaPlayer.isSeekable as NSNumber
    }
    
    public func setLooping(isLooping: NSNumber?) {
        
        let enableLooping = isLooping?.boolValue ?? false;
        self.vlcMediaPlayer.media?.addOption(enableLooping ? "--loop" : "--no-loop")
    }
    
    public func seek(position: NSNumber?) {
        
        self.vlcMediaPlayer.time = VLCTime(number: position ?? 0)
    }
    
    public func position() -> NSNumber? {
        
        return self.vlcMediaPlayer.time.value
    }
    
    public func duration() -> NSNumber? {
        
        return self.vlcMediaPlayer.media?.length.value ?? 0
        
    }
    
    public func setVolume(volume: NSNumber?) {
        
        self.vlcMediaPlayer.audio?.volume = volume?.int32Value ?? 100
    }
    
    public func getVolume() -> NSNumber? {
        
        return NSNumber(value: self.vlcMediaPlayer.audio?.volume ?? 100)
    }
    
    public func setPlaybackSpeed(speed: NSNumber?) {
        
        self.vlcMediaPlayer.rate = speed?.floatValue ?? 1
    }
    
    public func getPlaybackSpeed() -> NSNumber? {
        
        return NSNumber(value: self.vlcMediaPlayer.rate)
    }
    
    public func takeSnapshot() -> String? {
        
        let drawable: UIView = self.vlcMediaPlayer.drawable as! UIView
        let size = drawable.frame.size
        UIGraphicsBeginImageContextWithOptions(size, _: false, _: 0.0)
        let rec = drawable.frame
        drawable.drawHierarchy(in: rec, afterScreenUpdates: false)
        let image = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        let byteArray = (image ?? UIImage()).pngData()
        //
        return byteArray?.base64EncodedString()
    }
    
    public func getSpuTracksCount() -> NSNumber? {
        
        return NSNumber(value: self.vlcMediaPlayer.numberOfSubtitlesTracks)
    }
    
    public func getSpuTracks() -> [Int:String]? {
        
        return self.vlcMediaPlayer.subtitles()
    }
    
    public func setSpuTrack(spuTrackNumber: NSNumber?) {
        
        self.vlcMediaPlayer.currentVideoSubTitleIndex = spuTrackNumber?.int32Value ?? 0
    }
    
    public func getSpuTrack() -> NSNumber? {
        
        return NSNumber(value: self.vlcMediaPlayer.currentVideoSubTitleIndex)
    }
    
    public func setSpuDelay(delay: NSNumber?) {
        
        self.vlcMediaPlayer.currentVideoSubTitleDelay = delay?.intValue ?? 0
    }
    
    public func getSpuDelay() -> NSNumber? {
        
        return NSNumber(value: self.vlcMediaPlayer.currentVideoSubTitleDelay)
    }
    
    public func addSubtitleTrack(uri: String?, isSelected: NSNumber?) {
        
        // todo: check for file type
        guard let urlString = uri,
              let url = URL(string: urlString)
        else {
            return
        }
        self.vlcMediaPlayer.addPlaybackSlave(
            url,
            type: VLCMediaPlaybackSlaveType.subtitle,
            enforce: isSelected?.boolValue ?? true
        )
    }
    
    public func getAudioTracksCount() -> NSNumber? {
        
        return NSNumber(value: self.vlcMediaPlayer.numberOfAudioTracks)
    }
    
    public func getAudioTracks() -> [Int:String]? {
        
        return self.vlcMediaPlayer.audioTracks()
    }
    
    public func setAudioTrack(audioTrackNumber: NSNumber?) {
        
        self.vlcMediaPlayer.currentAudioTrackIndex = audioTrackNumber?.int32Value ?? 0
    }
    
    public func getAudioTrack() -> NSNumber? {
        
        return NSNumber(value: self.vlcMediaPlayer.currentAudioTrackIndex)
    }
    
    public func setAudioDelay(delay: NSNumber?) {
        
        self.vlcMediaPlayer.currentAudioPlaybackDelay = delay?.intValue ?? 0
    }
    
    public func getAudioDelay() -> NSNumber? {
        
        return NSNumber(value: self.vlcMediaPlayer.currentAudioPlaybackDelay)
    }
    
    public func addAudioTrack(uri: String?, isSelected: NSNumber?) {
        
        // todo: check for file type
        guard let urlString = uri,
              let url = URL(string: urlString)
        else {
            return
        }
        self.vlcMediaPlayer.addPlaybackSlave(
            url,
            type: VLCMediaPlaybackSlaveType.audio,
            enforce: isSelected?.boolValue ?? true
        )
    }
    
    public func getVideoTracksCount() -> NSNumber? {
        
        return NSNumber(value: self.vlcMediaPlayer.numberOfVideoTracks)
    }
    
    public func getVideoTracks() -> [Int:String]? {
        
        return self.vlcMediaPlayer.videoTracks()
    }
    
    public func setVideoTrack(videoTrackNumber: NSNumber?) {
        
        self.vlcMediaPlayer.currentVideoTrackIndex = videoTrackNumber?.int32Value ?? 0
    }
    
    public func getVideoTrack() -> NSNumber? {
        
        return NSNumber(value: self.vlcMediaPlayer.currentVideoTrackIndex)
    }
    
    public func setVideoScale(scale: NSNumber?) {
        
        self.vlcMediaPlayer.scaleFactor = scale?.floatValue ?? 1
    }
    
    public func getVideoScale() -> NSNumber? {
        
        return NSNumber(value: self.vlcMediaPlayer.scaleFactor)
    }
    
    public func setVideoAspectRatio(aspectRatio: String?) {
        
        let aspectRatio = UnsafeMutablePointer<Int8>(
            mutating: (aspectRatio as NSString?)?.utf8String!
        )
        self.vlcMediaPlayer.videoAspectRatio = aspectRatio
    }
    
    public func getVideoAspectRatio() -> String? {
        
        guard let aspectRatio = self.vlcMediaPlayer.videoAspectRatio else { return "1"};
        
        return String(cString: aspectRatio)
    }
    
    public func getAvailableRendererServices() -> [String]? {
        
        return self.vlcMediaPlayer.rendererServices()
    }
    
    public func startRendererScanning() {
        
        for rendererDiscoverer in rendererdiscoverers {
            rendererDiscoverer.stop()
            rendererDiscoverer.delegate = nil
        }
        rendererdiscoverers.removeAll()
        rendererEventChannelHandler.renderItems.removeAll()
        // chromecast service name: "Bonjour_renderer"
        let rendererServices = self.vlcMediaPlayer.rendererServices()
        for rendererService in rendererServices{
            guard let rendererDiscoverer
                    = VLCRendererDiscoverer(name: rendererService) else {
                continue
            }
            rendererDiscoverer.delegate = self.rendererEventChannelHandler
            rendererDiscoverer.start()
            rendererdiscoverers.append(rendererDiscoverer)
        }
    }
    
    public func stopRendererScanning() {
        
        for rendererDiscoverer in rendererdiscoverers {
            rendererDiscoverer.stop()
            rendererDiscoverer.delegate = nil
        }
        rendererdiscoverers.removeAll()
        rendererEventChannelHandler.renderItems.removeAll()
        if(self.vlcMediaPlayer.isPlaying){
            self.vlcMediaPlayer.pause()
        }
        self.vlcMediaPlayer.setRendererItem(nil)
    }
    
    public func getRendererDevices() -> [String: String]? {
        
        var rendererDevices: [String: String] = [:]
        let rendererItems = rendererEventChannelHandler.renderItems
        for (_, item) in rendererItems.enumerated() {
            rendererDevices[item.name] = item.name
        }
        return rendererDevices
    }
    
    public func cast(rendererDevice: String?) {
        
        if (self.vlcMediaPlayer.isPlaying){
            self.vlcMediaPlayer.pause()
        }
        let query = (rendererDevice ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Boş ad: yerel oynatmaya dön. contains("") her cihaza uyar.
        if query.isEmpty {
            self.vlcMediaPlayer.setRendererItem(nil)
            self.vlcMediaPlayer.play()
            return
        }
        let rendererItems = self.rendererEventChannelHandler.renderItems
        guard let rendererItem = rendererItems.first(where: { $0.name == query })
            ?? rendererItems.first(where: { $0.name.contains(query) }) else {
            self.vlcMediaPlayer.setRendererItem(nil)
            self.vlcMediaPlayer.play()
            return
        }
        // VLC cihazı .local adıyla bağlar; ağda IPv6 varsa TV'ye köşeli
        // parantezsiz IPv6 yayın adresi verir ve TV açamaz (Media load failed).
        // Aynı cihazı IPv4 adresiyle hedefleyen bir renderer item kullan.
        let resolver = CastIPv4Resolver(displayName: rendererItem.name)
        self.ipv4Resolver = resolver
        resolver.resolve(timeout: 3.0) { [weak self] host, port in
            guard let self = self else { return }
            self.ipv4Resolver = nil
            var target = rendererItem
            if let host = host, let item = VlcIPv4RendererItem.make(
                name: rendererItem.name, host: host, port: port, flags: rendererItem.flags) {
                NSLog("VLC cast: %@ -> IPv4 %@:%d", rendererItem.name, host, port)
                target = item
            } else {
                NSLog("VLC cast: %@ için IPv4 bulunamadı, VLC'nin kendi adresi kullanılıyor", rendererItem.name)
            }
            self.vlcMediaPlayer.setRendererItem(target)
            self.vlcMediaPlayer.play()
        }
    }
    private var ipv4Resolver: CastIPv4Resolver?
    
    public func startRecording(saveDirectory: String) -> NSNumber{
        return (!self.vlcMediaPlayer.startRecording(atPath: saveDirectory)) as NSNumber
    }
    
    public func stopRecording() -> NSNumber{
        return (!self.vlcMediaPlayer.stopRecording()) as NSNumber
    }
    
    public func dispose(){
        self.mediaEventChannel.setStreamHandler(nil);
        self.rendererEventChannel.setStreamHandler(nil);
        self.rendererdiscoverers.removeAll()
        self.rendererEventChannelHandler.renderItems.removeAll()
        self.vlcMediaPlayer.stop()
    }
    
    func setMediaPlayerUrl(uri: String, isAssetUrl: Bool, autoPlay: Bool, hwAcc: Int, options: [String]){
        self.vlcMediaPlayer.stop()
        
        var media: VLCMedia
        if(isAssetUrl){
            guard let path = Bundle.main.path(forResource: uri, ofType: nil)
            else {
                return
            }
            media = VLCMedia(path: path)
        }
        else{
            guard let url = URL(string: uri)
            else {
                return
            }
            media = VLCMedia(url: url)
        }
        
        if(!options.isEmpty){
            for option in options {
                media.addOption(option)
            }
        }
        
        switch HWAccellerationType.init(rawValue: hwAcc)
        {
        case .HW_ACCELERATION_DISABLED:
            media.addOption("--codec=avcodec")
            break

        case .HW_ACCELERATION_DECODING:
            media.addOption("--codec=all")
            media.addOption(":no-mediacodec-dr")
            media.addOption(":no-omxil-dr")
            break

        case .HW_ACCELERATION_FULL:
            media.addOption("--codec=all")
            break

        case .HW_ACCELERATION_AUTOMATIC:
            break

        case .none:
            break
        }
        
        self.vlcMediaPlayer.media = media
//        self.vlcMediaPlayer.media.parse(withOptions: VLCMediaParsingOptions(VLCMediaParseLocal | VLCMediaFetchLocal | VLCMediaParseNetwork | VLCMediaFetchNetwork))
        self.vlcMediaPlayer.play()
        if(!autoPlay){
            self.vlcMediaPlayer.stop()
        }
    }
}

class VLCRendererEventStreamHandler: NSObject, FlutterStreamHandler, VLCRendererDiscovererDelegate {
    
    private var rendererEventSink: FlutterEventSink?
    var renderItems:[VLCRendererItem] = [VLCRendererItem]()
    
    
    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        
        rendererEventSink = events
        return nil
    }
    
    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        
        rendererEventSink = nil
        return nil
    }
    
    func rendererDiscovererItemAdded(_ rendererDiscoverer: VLCRendererDiscoverer, item: VLCRendererItem) {
        
        self.renderItems.append(item)
        
        guard let rendererEventSink = self.rendererEventSink else { return }
        rendererEventSink([
            "event": "attached",
            "id": item.name,
            "name" : item.name,
        ])
    }
    
    func rendererDiscovererItemDeleted(_ rendererDiscoverer: VLCRendererDiscoverer, item: VLCRendererItem) {
        
        if let index = renderItems.firstIndex(of: item) {
            renderItems.remove(at: index)
        }
        
        guard let rendererEventSink = self.rendererEventSink else { return }
        rendererEventSink([
            "event": "detached",
            "id": item.name,
            "name" : item.name,
        ])
    }
}

class VLCPlayerEventStreamHandler: NSObject, FlutterStreamHandler, VLCMediaPlayerDelegate, VLCMediaDelegate  {
    
    private var mediaEventSink: FlutterEventSink?
    
    func onListen(withArguments _: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        
        mediaEventSink = events
        return nil
    }
    
    func onCancel(withArguments _: Any?) -> FlutterError? {
        
        mediaEventSink = nil
        return nil
    }
    
    func mediaPlayerStateChanged(_ aNotification: Notification) {
        guard let mediaEventSink = self.mediaEventSink else { return }
        
        let player = aNotification.object as? VLCMediaPlayer
        let media = player?.media
        let height = player?.videoSize.height ?? 0
        let width = player?.videoSize.width ?? 0
        let audioTracksCount = player?.numberOfAudioTracks ?? 0
        let activeAudioTrack = player?.currentAudioTrackIndex ?? 0
        let spuTracksCount = player?.numberOfSubtitlesTracks ?? 0
        let activeSpuTrack = player?.currentVideoSubTitleIndex ?? 0
        let duration =  media?.length.value ?? 0
        let speed = player?.rate ?? 1
        let position = player?.time.value?.intValue ?? 0
        let buffering = 100.0
        let isPlaying = player?.isPlaying ?? false
                
        switch player?.state
        {
        case .opening:
            mediaEventSink([
                "event":"opening",
            ])
            break
            
        case .paused:
            mediaEventSink([
                "event":"paused",
            ])
            break
            
        case .stopped:
            mediaEventSink([
                "event": "stopped",
            ])
            break
            
        case .playing:
            mediaEventSink([
                "event": "playing",
                "height": height,
                "width":  width,
                "speed": speed,
                "duration": duration,
                "audioTracksCount": audioTracksCount,
                "activeAudioTrack": activeAudioTrack,
                "spuTracksCount": spuTracksCount,
                "activeSpuTrack": activeSpuTrack,
            ])
            break
            
        case .ended:
            mediaEventSink([
                "event": "ended",
                "position": position
            ])
            break
            
        case .buffering:
            mediaEventSink([
                "event": "timeChanged",
                "height": height,
                "width":  width,
                "speed": speed,
                "duration": duration,
                "position": position,
                "buffer": buffering,
                "audioTracksCount": audioTracksCount,
                "activeAudioTrack": activeAudioTrack,
                "spuTracksCount": spuTracksCount,
                "activeSpuTrack": activeSpuTrack,
                "isPlaying": isPlaying,
            ])
            break
            
        case .error:
            /*mediaEventSink(
             FlutterError(
             code: "500",
             message: "Player State got an error",
             details: nil)
             )*/
            mediaEventSink([
                "event": "error",
            ])
            break
            
        case .esAdded:
            break
            
        default:
            break
        }
    }
    
    func mediaPlayerStartedRecording(_ player: VLCMediaPlayer) {
        guard let mediaEventSink = self.mediaEventSink else { return }
                
        mediaEventSink([
            "event": "recording",
            "isRecording": true,
            "recordPath": "",
        ])
    }
    
    func mediaPlayer(_ player: VLCMediaPlayer, recordingStoppedAtPath path: String) {
        guard let mediaEventSink = self.mediaEventSink else { return }
        
        mediaEventSink([
            "event": "recording",
            "isRecording": false,
            "recordPath": path ,
        ])
    }
    
    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        guard let mediaEventSink = self.mediaEventSink else { return }
        
        let player = aNotification.object as? VLCMediaPlayer
        //
        let height = player?.videoSize.height ?? 0
        let width = player?.videoSize.width ?? 0
        let speed = player?.rate ?? 1
        let duration = player?.media?.length.value ?? 0
        let audioTracksCount = player?.numberOfAudioTracks ?? 0
        let activeAudioTrack = player?.currentAudioTrackIndex ?? 0
        let spuTracksCount = player?.numberOfSubtitlesTracks ?? 0
        let activeSpuTrack = player?.currentVideoSubTitleIndex ?? 0
        let buffering = 100.0
        let isPlaying = player?.isPlaying ?? false
        //
        if let position = player?.time.value {
            mediaEventSink([
                "event": "timeChanged",
                "height": height,
                "width":  width,
                "speed": speed,
                "duration": duration,
                "position": position,
                "buffer": buffering,
                "audioTracksCount": audioTracksCount,
                "activeAudioTrack": activeAudioTrack,
                "spuTracksCount": spuTracksCount,
                "activeSpuTrack": activeSpuTrack,
                "isPlaying": isPlaying,
            ])
        }
    }
}

enum DataSourceType: Int
{
    case ASSET = 0
    case NETWORK = 1
    case FILE = 2
}

enum HWAccellerationType: Int
{
    case HW_ACCELERATION_AUTOMATIC = 0
    case HW_ACCELERATION_DISABLED = 1
    case HW_ACCELERATION_DECODING = 2
    case HW_ACCELERATION_FULL = 3
}


extension VLCMediaPlayer {
    
    func subtitles() -> [Int: String] {
        guard let indexs = videoSubTitlesIndexes as? [Int],
              let names = videoSubTitlesNames as? [String],
              indexs.count == names.count
        else {
            return [:]
        }
        
        var subtitles: [Int: String] = [:]
        
        var i = 0
        for index in indexs {
            if index >= 0 {
                let name = names[i]
                subtitles[Int(index)] = name
            }
            i = i + 1
        }
        
        return subtitles
    }
    
    func audioTracks() -> [Int: String] {
        guard let indexs = audioTrackIndexes as? [Int],
              let names = audioTrackNames as? [String],
              indexs.count == names.count
        else {
            return [:]
        }
        
        var audios: [Int: String] = [:]
        
        var i = 0
        for index in indexs {
            if index >= 0 {
                let name = names[i]
                audios[Int(index)] = name
            }
            i = i + 1
        }
        
        return audios
    }
    
    func videoTracks() -> [Int: String]{
        
        guard let indexs = videoTrackIndexes as? [Int],
              let names = videoTrackNames as? [String],
              indexs.count == names.count
        else {
            return [:]
        }
        
        var videos: [Int: String] = [:]
        
        var i = 0
        for index in indexs {
            if index >= 0 {
                let name = names[i]
                videos[Int(index)] = name
            }
            i = i + 1
        }
        
        return videos
    }
    
    func rendererServices() -> [String]{
        
        let renderers = VLCRendererDiscoverer.list()
        var services : [String] = []
        
        renderers?.forEach({ (VLCRendererDiscovererDescription) in
            services.append(VLCRendererDiscovererDescription.name)
        })
        return services
    }
    
}


#if DEBUG
/// Teşhis: libvlc mesajlarını NSLog'a basar (flutter run konsolunda görünür).
/// Hata/uyarıların hepsi; debug/info yalnız TV'ye aktarma zincirinden.
final class VlcDebugNSLogger: NSObject, VLCLogging {
    var level: VLCLogLevel = .debug
    private static let castModules = ["chromecast", "transcode", "stream out", "stream_out", "sout", "mux", "encoder", "demux_filter", "packetizer"]

    func handleMessage(_ message: String, logLevel: VLCLogLevel, context: VLCLogContext?) {
        let module = context?.module ?? "?"
        let type = context?.objectType ?? "?"
        if logLevel.rawValue > VLCLogLevel.warning.rawValue {
            let key = "\(module) \(type)".lowercased()
            guard Self.castModules.contains(where: { key.contains($0) }) else { return }
        }
        let tag = ["E", "W", "I", "D"][min(max(Int(logLevel.rawValue), 0), 3)]
        let line = "VLC/\(tag) \(type) \(module): \(message)"
        NSLog("%@", line)
        Self.queue.async { Self.append(line) }
    }

    // flutter run native logu her zaman iletmiyor; Documents/vlc_debug.log'a da yaz.
    private static let queue = DispatchQueue(label: "vlc.debug.log")
    private static let fileURL: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("vlc_debug.log")
    }()
    private static var handle: FileHandle? = {
        FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        return try? FileHandle(forWritingTo: fileURL)
    }()
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private static func append(_ line: String) {
        guard let h = handle, let data = "\(stamp.string(from: Date())) \(line)\n".data(using: .utf8) else { return }
        h.write(data)
    }
}
#endif


/// Chromecast cihazını Bonjour ile bulup IPv4 adresini çıkarır.
/// VLC'nin bonjour modülüyle aynı görünen adı üretir: "fn (md)".
final class CastIPv4Resolver: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let displayName: String
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var completion: ((String?, Int) -> Void)?

    init(displayName: String) {
        self.displayName = displayName
    }

    func resolve(timeout: TimeInterval, completion: @escaping (String?, Int) -> Void) {
        self.completion = completion
        browser.delegate = self
        browser.searchForServices(ofType: "_googlecast._tcp.", inDomain: "local.")
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish(nil, 0)
        }
    }

    private func finish(_ host: String?, _ port: Int) {
        guard let done = completion else { return }
        completion = nil
        browser.stop()
        services.forEach { $0.stop() }
        services.removeAll()
        done(host, port)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 2.5)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard completion != nil, Self.displayName(of: sender) == displayName else { return }
        if let ip = Self.ipv4(of: sender) {
            finish(ip, sender.port > 0 ? sender.port : 8009)
        }
    }

    static func displayName(of s: NetService) -> String {
        guard let txt = s.txtRecordData() else { return s.name }
        let d = NetService.dictionary(fromTXTRecord: txt)
        if let md = d["md"], let fn = d["fn"],
           let model = String(data: md, encoding: .utf8),
           let name = String(data: fn, encoding: .utf8) {
            return "\(name) (\(model))"
        }
        return s.name
    }

    static func ipv4(of s: NetService) -> String? {
        for data in s.addresses ?? [] {
            let ip: String? = data.withUnsafeBytes { raw in
                guard let sa = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self),
                      sa.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
                var addr = raw.baseAddress!.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                guard inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
                return String(cString: buf)
            }
            if let ip = ip { return ip }
        }
        return nil
    }
}

/// VLC'nin bonjour modülünün yaptığı gibi bir chromecast renderer item'ı,
/// ancak "chromecast://<IPv4>:<port>" adresiyle oluşturur.
enum VlcIPv4RendererItem {
    private typealias NewFn = @convention(c) (
        UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, Int32
    ) -> UnsafeMutableRawPointer?
    private typealias ReleaseFn = @convention(c) (UnsafeMutableRawPointer) -> Void
    // ARC'yi karıştırmamak için alloc/init ham işaretçiyle çağrılır (alloc +1, init self'i tüketir, +1 döner).
    private typealias AllocFn = @convention(c) (AnyClass, Selector) -> UnsafeMutableRawPointer?
    private typealias InitFn = @convention(c) (UnsafeMutableRawPointer, Selector, UnsafeMutableRawPointer) -> UnsafeMutableRawPointer?

    private static let vlcCanVideo: Int32 = 0x0002 // VLC_RENDERER_CAN_VIDEO

    static func make(name: String, host: String, port: Int, flags: Int32) -> VLCRendererItem? {
        let rtld = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let newSym = dlsym(rtld, "vlc_renderer_item_new"),
              let relSym = dlsym(rtld, "vlc_renderer_item_release") else { return nil }
        let newItem = unsafeBitCast(newSym, to: NewFn.self)
        let release = unsafeBitCast(relSym, to: ReleaseFn.self)

        let allocSel = NSSelectorFromString("alloc")
        let sel = NSSelectorFromString("initWithRendererItem:")
        guard let allocM = class_getClassMethod(VLCRendererItem.self, allocSel),
              let method = class_getInstanceMethod(VLCRendererItem.self, sel) else { return nil }
        let allocFn = unsafeBitCast(method_getImplementation(allocM), to: AllocFn.self)
        let initFn = unsafeBitCast(method_getImplementation(method), to: InitFn.self)

        let uri = "chromecast://\(host):\(port)"
        let extra: String? = (flags & vlcCanVideo) != 0 ? nil : "no-video"
        guard let raw = name.withCString({ n in
            uri.withCString { u in
                "cc_demux".withCString { demux in
                    "".withCString { icon in
                        if let extra = extra {
                            return extra.withCString { e in newItem("chromecast", n, u, e, demux, icon, flags) }
                        }
                        return newItem("chromecast", n, u, nil, demux, icon, flags)
                    }
                }
            }
        }) else { return nil }

        // initWithRendererItem: kendi referansını alır (hold); bizimkini bırak.
        defer { release(raw) }
        guard let allocated = allocFn(VLCRendererItem.self, allocSel),
              let inited = initFn(allocated, sel, raw) else { return nil }
        return Unmanaged<VLCRendererItem>.fromOpaque(inited).takeRetainedValue()
    }
}
