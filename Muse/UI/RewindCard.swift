import AppKit
import SwiftUI

/* ---------------- summary card (shareable) ---------------- */

struct RewindCard: View {
    let stats: RewindStats
    let year: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image("Logo").resizable().scaledToFit().frame(width: 30, height: 30)
                RT("MUSE REWIND \(String(year))", 18, color: Color(hex: "#E9B8FF"), lines: 1)
                Spacer()
            }
            HStack(alignment: .top, spacing: 14) {
                Cover(path: stats.topArtists.first?.coverUrl, seed: stats.topArtists.first?.label ?? "a", size: 120, corner: 14)
                VStack(alignment: .leading, spacing: 6) {
                    RT("Λεπτά", 12, .semi).opacity(0.75)
                    RT(RW.num(Int(stats.totals.minutes)), 30, lines: 1)
                    RT("Είδος", 12, .semi).opacity(0.75)
                    RT(stats.topGenres.first?.label ?? "—", 19, lines: 1)
                }
            }
            HStack(alignment: .top, spacing: 16) {
                column("Top καλλιτέχνες", stats.topArtists.prefix(5).map(\.label))
                column("Top τραγούδια", stats.topTracks.prefix(5).map { $0.title ?? "" })
            }
            RT("usemuse.space", 12, .semi).opacity(0.6)
        }
        .foregroundColor(.white)
        .padding(22)
        .frame(width: 360, alignment: .leading)
        .background(
            ZStack {
                Color(hex: "#0B0814")
                if let img = RWArt.image("rw_share") {
                    Image(nsImage: img).resizable().scaledToFill()
                }
                LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
            }
            .clipped()
        )
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
    }

    private func column(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            RT(title, 12, .semi, lines: 1).opacity(0.75)
            ForEach(Array(items.enumerated()), id: \.offset) { i, s in
                RT("\(i + 1). \(s)", 14, .semi, lines: 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RewindSummary: View {
    let stats: RewindStats
    let year: Int
    @State private var image: NSImage?
    @State private var shown = false
    @State private var saved = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            RT("Αυτή ήταν η χρονιά σου", 24).modifier(Rise(shown: shown, delay: 0))
            RewindCard(stats: stats, year: year)
                .shadow(color: .black.opacity(0.4), radius: 30, y: 14)
                .scaleEffect(shown ? 1 : 0.85)
                .opacity(shown ? 1 : 0)
                .animation(.spring(response: 0.8, dampingFraction: 0.7).delay(0.1), value: shown)
            if let image {
                HStack(spacing: 10) {
                    Button { share(image) } label: {
                        Label(tr("Κοινοποίηση"), systemImage: "square.and.arrow.up")
                            .font(rwFont(15, .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(Capsule().fill(Color.white))
                    }
                    .buttonStyle(.plain)
                    Button { save(image) } label: {
                        Label(saved ? tr("Αποθηκεύτηκε") : tr("Αποθήκευση εικόνας"), systemImage: saved ? "checkmark" : "arrow.down.to.line")
                            .font(rwFont(15, .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(Capsule().stroke(Color.white.opacity(0.55), lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
        }
        .onAppear {
            shown = true
            Task { @MainActor in
                // give the covers a moment to arrive, then render the card for sharing
                try? await Task.sleep(nanoseconds: 900_000_000)
                image = renderCard(stats: stats, year: year)
            }
        }
    }

    /// 2× PNG of the card (the same picture on the iPhone is a 3× screenshot, so it stays sharp in chats).
    private func renderCard(stats: RewindStats, year: Int) -> NSImage? {
        let r = ImageRenderer(content: RewindCard(stats: stats, year: year))
        r.scale = 2
        return r.nsImage
    }

    private func share(_ img: NSImage) {
        guard let png = pngData(img) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Muse-Rewind-\(year).png")
        try? png.write(to: url)
        guard let view = NSApp.keyWindow?.contentView else { NSSound.beep(); return }
        NSSharingServicePicker(items: [url]).show(relativeTo: NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1), of: view, preferredEdge: .maxY)
    }

    private func save(_ img: NSImage) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Muse-Rewind-\(year).png"
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url, let png = pngData(img) else { return }
        do {
            try png.write(to: url)
            saved = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { saved = false }
        } catch {
            NSSound.beep()
        }
    }

    private func pngData(_ img: NSImage) -> Data? {
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

/* ---------------- entry on Home ---------------- */

struct RewindBanner: View {
    let year: Int
    let open: () -> Void
    @State private var shine = false

    static let accent = Color(hex: "#FF5EC4")

    var body: some View {
        Button(action: open) {
            ZStack(alignment: .leading) {
                Color(hex: "#0B0814")
                if let img = RWArt.image("rw_banner") {
                    // The art is ~11:1; an overlay never sizes its parent (same bug as the iPhone).
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: 96)
                        .overlay(Image(nsImage: img).resizable().scaledToFill())
                        .clipped()
                }
                LinearGradient(colors: [.black.opacity(0.65), .black.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
                Sparkles(accent: Self.accent, seed: 7, count: 12, scale: 0.7)
                GeometryReader { g in
                    LinearGradient(colors: [.clear, .white.opacity(0.22), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 120)
                        .rotationEffect(.degrees(20))
                        .offset(x: shine ? g.size.width + 120 : -240)
                }
                .allowsHitTesting(false)
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        RT("MUSE REWIND \(String(year))", 22, lines: 1)
                        RT("Η χρονιά σου στη μουσική είναι εδώ", 14, .semi, lines: 1).opacity(0.9)
                    }
                    Spacer()
                    Image(systemName: "play.circle.fill").font(.system(size: 38))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 18)
            }
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: Color(hex: "#784BA0").opacity(0.45), radius: 14, y: 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear { withAnimation(.linear(duration: 3.2).repeatForever(autoreverses: false)) { shine = true } }
    }
}
