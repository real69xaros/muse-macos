import AppKit
import CoreAudio
import SwiftUI

/* ---------------- colours (same presets as the other apps, synced through the account) ---------------- */

enum Theme {
    static var pref = ThemePref()

    static let presets: [(id: String, name: String, a1: String, a2: String)] = [
        ("muse", "Muse", "#965CD6", "#F07062"),
        ("ocean", "Ωκεανός", "#1D6FE8", "#3ECFCF"),
        ("emerald", "Σμαράγδι", "#0F9F8A", "#3DDB7A"),
        ("sunset", "Ηλιοβασίλεμα", "#FF5A36", "#FFB347"),
        ("rose", "Τριαντάφυλλο", "#F43F8C", "#FF8A7A"),
        ("aurora", "Σέλας", "#8B5CF6", "#22D3EE"),
        ("gold", "Χρυσό", "#E8A017", "#FFE08A"),
        ("crimson", "Βυσσινί", "#E11D48", "#FB7185"),
        ("midnight", "Μεσάνυχτα", "#3B82F6", "#A855F7"),
        ("mint", "Μέντα", "#14B8A6", "#A3E635"),
        ("candy", "Καραμέλα", "#F472B6", "#818CF8"),
        ("mono", "Μονόχρωμο", "#A1A1AA", "#F4F4F5"),
    ]

    static var accent: Color { Color(hex: pref.a1) }
    static var accent2: Color { Color(hex: pref.a2) }
    static var bg: Color { pref.tint ? mix("#121016", pref.a1, 0.10) : Color(hex: "#121016") }
    static var card: Color { pref.tint ? mix("#1D1A24", pref.a1, 0.10) : Color(hex: "#1D1A24") }
    static var card2: Color { pref.tint ? mix("#2A2633", pref.a1, 0.12) : Color(hex: "#2A2633") }
    static let text = Color.white
    static let muted = Color(white: 0.64)
    static var gradient: LinearGradient { LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing) }

    private static func mix(_ a: String, _ b: String, _ t: Double) -> Color {
        let x = rgb(a), y = rgb(b)
        return Color(red: x.0 + (y.0 - x.0) * t, green: x.1 + (y.1 - x.1) * t, blue: x.2 + (y.2 - x.2) * t)
    }
    static func rgb(_ hex: String) -> (Double, Double, Double) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x965CD6
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x965CD6
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// Stable colour for things without a cover (placeholder gradients).
func seedColor(_ seed: String) -> Color {
    var h: UInt64 = 1469598103934665603
    for b in seed.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    return Color(hue: Double(h % 360) / 360, saturation: 0.55, brightness: 0.62)
}

/* ---------------- Liquid Glass (macOS 26) with a material fallback ---------------- */

enum Native {
    /// True when the system draws Liquid Glass (macOS 26 SDK and a Mac on macOS 26+).
    static var glass: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return true }
        #endif
        return false
    }
}

extension View {
    /// Liquid Glass behind the view on macOS 26+, a blurred material before that.
    func museGlass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            var g = Glass.regular
            if let tint { g = g.tint(tint) }
            if interactive { g = g.interactive() }
            return AnyView(self.glassEffect(g, in: shape))
        }
        #endif
        return AnyView(self.background(.regularMaterial, in: shape).overlay(shape.stroke(Color.white.opacity(0.08), lineWidth: 1)))
    }

    func museGlass(tint: Color? = nil, interactive: Bool = false) -> some View {
        museGlass(Capsule(), tint: tint, interactive: interactive)
    }

    /// Play / pause and other SF Symbols morph into each other (macOS 14+).
    @ViewBuilder
    func symbolMorph() -> some View {
        if #available(macOS 14, *) {
            self.contentTransition(.symbolEffect(.replace))
        } else {
            self
        }
    }

    @ViewBuilder
    func symbolBounce<T: Equatable>(_ value: T) -> some View {
        if #available(macOS 14, *) {
            self.symbolEffect(.bounce, value: value)
        } else {
            self
        }
    }

    /// Pointing-hand cursor over clickable things that are not buttons.
    func linkCursor() -> some View {
        onHover { inside in
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
}

/// Buttons that shrink a little while pressed, like system controls.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.92
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

/* ---------------- images ---------------- */

/// Memory + disk cached image loading (covers are fetched once, then come from the cache).
final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()
    private let memory = NSCache<NSURL, NSImage>()
    /// Latest image per cover path (any size): shown while a bigger size loads.
    private let byPath = NSCache<NSString, NSImage>()
    private var inflight: [URL: Task<NSImage?, Never>] = [:]
    private let lock = NSLock()

    init() {
        memory.countLimit = 500
        byPath.countLimit = 500
    }

    private func locked<T>(_ f: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return f()
    }

    func cached(_ url: URL) -> NSImage? { memory.object(forKey: url as NSURL) }

    func anyCached(_ path: String?) -> NSImage? {
        guard let path, !path.isEmpty else { return nil }
        return byPath.object(forKey: path as NSString)
    }

    func image(_ url: URL, path: String? = nil) async -> NSImage? {
        if let m = cached(url) { return m }
        let task: Task<NSImage?, Never> = locked {
            if let t = inflight[url] { return t }
            let t = Task.detached(priority: .userInitiated) { [weak self] () -> NSImage? in
                await self?.fetch(url, path: path)
            }
            inflight[url] = t
            return t
        }
        let img = await task.value
        locked { inflight[url] = nil }
        return img
    }

    private func fetch(_ url: URL, path: String?) async -> NSImage? {
        for attempt in 0..<4 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 700_000_000) }
            var req = URLRequest(url: url, timeoutInterval: 20)
            req.cachePolicy = attempt == 0 ? .returnCacheDataElseLoad : .reloadIgnoringLocalCacheData
            guard let (data, resp) = try? await API.shared.session.data(for: req) else { continue }
            if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
                if h.statusCode == 404 { return nil }
                continue
            }
            guard let img = NSImage(data: data) else { continue }
            memory.setObject(img, forKey: url as NSURL)
            if let path, !path.isEmpty { byPath.setObject(img, forKey: path as NSString) }
            return img
        }
        return nil
    }
}

extension NSImage {
    /// Average colour, for page headers and the now-playing background.
    var averageColor: Color? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = 8, h = 8
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var r = 0, g = 0, b = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            r += Int(px[i])
            g += Int(px[i + 1])
            b += Int(px[i + 2])
        }
        let n = Double(w * h) * 255
        return Color(red: Double(r) / n, green: Double(g) / n, blue: Double(b) / n)
    }
}

struct Cover: View {
    let path: String?
    let seed: String
    var size: CGFloat
    var corner: CGFloat = 6
    var circle = false
    var loadSize: Int? = nil

    @State private var image: NSImage?

    private var url: URL? {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        return API.shared.coverURL(path, size: loadSize ?? max(96, Int(size * scale)))
    }

    var body: some View {
        let u = url
        let shown = u.flatMap { ImageLoader.shared.cached($0) } ?? image ?? ImageLoader.shared.anyCached(path)
        ZStack {
            if let image = shown {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [seedColor(seed).opacity(0.95), seedColor(seed + "x").opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: circle ? "person.fill" : "music.note").font(.system(size: size * 0.32, weight: .semibold)).foregroundColor(.white.opacity(0.85)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: circle ? size / 2 : corner, style: .continuous))
        .task(id: u) {
            guard let url = u else { image = nil; return }
            if let c = ImageLoader.shared.cached(url) {
                image = c
                return
            }
            if let img = await ImageLoader.shared.image(url, path: path) { image = img }
        }
    }
}

/// Generated cover of a "Made by Muse" chart: gradient + logo + title.
struct ChartArt: View {
    let p: Playlist
    var size: CGFloat

    var body: some View {
        let c1 = p.colors.first.map { Color(hex: $0) } ?? Theme.accent
        let c2 = p.colors.dropFirst().first.map { Color(hex: $0) } ?? Theme.accent2
        let title = chartTitle(p)
        let longest: Int = max(1, title.components(separatedBy: " ").map { (w: String) -> Int in w.count }.max() ?? 1)
        let fs = min(size * 0.15, size * 0.8 / (CGFloat(longest) * 0.62))
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [c1, c2], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image("Logo").resizable().scaledToFit().frame(width: size * 0.18).padding(size * 0.08).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Text(title).font(.system(size: max(7, fs), weight: .heavy)).foregroundColor(.white).lineLimit(3).padding(size * 0.08)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: max(4, size * 0.05), style: .continuous))
    }
}

/// Split cover from the two Blend users' profile pictures.
struct BlendArt: View {
    let users: [BlendUser]
    var size: CGFloat
    var corner: CGFloat = 6

    var body: some View {
        let a = users.first
        let b = users.dropFirst().first
        HStack(spacing: 2) {
            blendHalf(a, seed: (a?.id).flatMap { $0.isEmpty ? nil : $0 } ?? "a")
            blendHalf(b, seed: (b?.id).flatMap { $0.isEmpty ? nil : $0 } ?? "b")
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: max(4, corner), style: .continuous))
    }

    @ViewBuilder
    private func blendHalf(_ u: BlendUser?, seed: String) -> some View {
        ZStack {
            LinearGradient(colors: [seedColor(seed), seedColor(seed + "x")], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let name = u?.name, !name.isEmpty {
                Text(initials(name)).font(.system(size: size * 0.18, weight: .bold)).foregroundColor(.white)
            }
            if let path = u?.avatarUrl, !path.isEmpty {
                Cover(path: path, seed: seed, size: size, corner: 0)
                    .frame(width: size, height: size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .clipped()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

struct PlaylistArt: View {
    @EnvironmentObject var store: Store
    let p: Playlist
    var size: CGFloat
    var corner: CGFloat = 6

    var body: some View {
        if p.blend {
            BlendArt(users: p.users, size: size, corner: corner)
        } else if p.muse {
            ChartArt(p: p, size: size)
        } else {
            Cover(path: store.playlistCover(p), seed: p.id, size: size, corner: corner)
        }
    }
}

struct LikedArt: View {
    var size: CGFloat
    var corner: CGFloat = 6
    var body: some View {
        LinearGradient(colors: [Color(red: 0.31, green: 0.17, blue: 0.85), Color(red: 0.94, green: 0.67, blue: 0.99)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(Image(systemName: "heart.fill").font(.system(size: size * 0.38)).foregroundColor(.white))
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

struct DownloadsArt: View {
    var size: CGFloat
    var corner: CGFloat = 6
    var body: some View {
        Image(systemName: "arrow.down.circle.fill").font(.system(size: size * 0.45)).foregroundColor(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(Theme.gradient))
    }
}

/// Average colour of a cover (for page headers); grey until it is loaded.
struct CoverColor: ViewModifier {
    let path: String?
    @Binding var color: Color
    func body(content: Content) -> some View {
        content.task(id: path) {
            guard let url = API.shared.coverURL(path, size: 300), let img = await ImageLoader.shared.image(url), let c = img.averageColor else { return }
            withAnimation(.easeOut(duration: 0.4)) { color = c }
        }
    }
}

/* ---------------- share links (same addresses as the other apps and the Discord buttons) ---------------- */

enum ShareLinks {
    static let web = "https://usemuse.space/play/"
    static let site = "https://usemuse.space/"

    /// https://usemuse.space/t/<trackId>  (opens muse://track/<trackId>)
    static func track(_ t: Track) -> URL { URL(string: site + "t/" + enc(t.id))! }
    /// https://usemuse.space/a/<id of the album's first track>  (opens muse://album/<trackId>)
    static func album(_ al: Album) -> URL {
        guard let first = al.tracks.first else { return URL(string: web)! }
        return URL(string: site + "a/" + enc(first.id))!
    }
    /// https://usemuse.space/ar/<lowercase trimmed name>  (opens muse://artist/<name>)
    static func artist(_ name: String) -> URL { URL(string: site + "ar/" + enc(name.trimmingCharacters(in: .whitespaces).lowercased()))! }
    static func playlist(_ id: String) -> URL { URL(string: site + "p/" + enc(id))! }

    static func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }
}

/* ---------------- Discord status ---------------- */

/// Same flow as the PC / Android apps: account linking (browser) + Discord's own presence API,
/// so the status shows even with the Discord app closed; the app's local socket as the fallback.
/// See `Discord.swift`.
@MainActor
enum DiscordStatus {
    static func setToken(appId: UInt64, token: String) { DiscordPresence.shared.setToken(token) }
    static func clearToken() { DiscordPresence.shared.setToken(nil) }
    static func set(_ np: DiscordNowPlaying?) { DiscordPresence.shared.set(np) }
    static func clear() { DiscordPresence.shared.clear() }
}

/* ---------------- speakers (Core Audio output devices) ---------------- */

struct AudioDevice: Identifiable, Hashable {
    let uid: String
    let name: String
    var id: String { uid }
}

enum AudioDevices {
    /// Every device that can play sound, in the order macOS lists them.
    static func outputs() -> [AudioDevice] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasOutput(id), let uid = string(id, kAudioDevicePropertyDeviceUID), let name = string(id, kAudioObjectPropertyName) else { return nil }
            return AudioDevice(uid: uid, name: name)
        }
    }

    private static func hasOutput(_ id: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr && size > 0
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }
}
