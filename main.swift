// XMB Wallpaper: a standalone macOS live wallpaper port of the "PS3 XMB V2" Wallpaper Engine scene
// (Steam Workshop 2538713679), by way of the KDE Plasma port. Personal use only.
import AppKit
import MetalKit
import ServiceManagement

// MARK: - Settings (same values as the KDE port's Xmb.qml)

let freqC: Double = 0.1        // "Wave freq"
let freqT: Float = 0.236       // "Twist freq"
let waveMid: Double = 0.55
let waveAmp: Double = 0.45
let waveThick: Double = 0.7
let particleScale: Double = 0.4

func waveCenter(_ x: Double, _ time: Double) -> Double {
    let x = 1.0 - x
    let t = time * freqC
    return waveMid + waveAmp * (0.15 * cos(x * 2.2 - t) + 0.02 * cos(x * 2.2 + t)
        + 0.07 * cos(2.5 * (x * 2.2 + t)) + 0.01 * cos(2.5 * (x * 2.2 - t)))
}

// MARK: - Images

struct RGBAImage {
    let width: Int, height: Int
    let pixels: [UInt8]   // premultiplied RGBA, like Qt's uploaded textures

    init(_ name: String) {
        let url = Bundle.main.url(forResource: name, withExtension: "png")!
        let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
        let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        let w = img.width, h = img.height
        width = w; height = h
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        buf.withUnsafeMutableBytes { p in
            let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        pixels = buf
    }

    func texture(_ device: MTLDevice) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        let t = device.makeTexture(descriptor: d)!
        pixels.withUnsafeBytes { p in
            t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: p.baseAddress!, bytesPerRow: width * 4)
        }
        return t
    }

    /// Linear, clamp-to-edge sample of row 0 at x in 0...1 (as a GPU would sample a 1-pixel-high table)
    func sampleRow(_ x: Double) -> SIMD4<Float> {
        let f = min(max(x * Double(width) - 0.5, 0), Double(width - 1))
        let i0 = Int(f), i1 = min(i0 + 1, width - 1)
        let w = Float(f - Double(i0))
        func px(_ i: Int) -> SIMD4<Float> {
            SIMD4(Float(pixels[i * 4]), Float(pixels[i * 4 + 1]), Float(pixels[i * 4 + 2]), Float(pixels[i * 4 + 3])) / 255
        }
        return px(i0) * (1 - w) + px(i1) * w
    }

    /// Qt's fillUniformArrayFromImage: the alpha of the image scaled (nearest) to 64x1
    func alphaTable64() -> [Float] {
        (0..<64).map { i in
            let x = min(width - 1, Int((Double(i) + 0.5) * Double(width) / 64))
            return Float(pixels[x * 4 + 3]) / 255
        }
    }
}

// MARK: - Particles (Qt Quick Particles semantics)

struct Particle {
    var x: Float, y: Float, vx: Float, vy: Float, size: Float
    var born: Double, life: Double
    var color: SIMD4<Float>     // vColor, 0...1, not premultiplied (as Qt stores it)
}

struct EmitterSpec {
    let x: Double           // centre x, fraction of width
    let followX: Double     // x on the wave whose height it follows
    let w: Double, h: Double // in units of s (height / 2160)
    let rate: Double
    let size: Double, sizeVar: Double
}

struct ParticleGroup {
    let emitters: [EmitterSpec]
    let alpha: Double, alphaVar: Double
    let opacity: [Float]
    var acc: [Double]
    var particles: [Particle] = []

    init(emitters: [EmitterSpec], alpha: Double, alphaVar: Double, opacity: [Float]) {
        self.emitters = emitters; self.alpha = alpha; self.alphaVar = alphaVar; self.opacity = opacity
        acc = Array(repeating: 0, count: emitters.count)
    }

    // ImageParticle color: Qt.rgba(0.9706, 0.9157, 0.9588, 1), red/green/blue variation 0.022/0.084/0.041
    static let base: SIMD3<Double> = [248, 234, 245]
    static let variation: SIMD3<Double> = [0.022, 0.084, 0.041]

    mutating func emit(from t0: Double, to t1: Double, waveTime: Double, width W: Double, height H: Double) {
        let s = H / 2160
        for (i, e) in emitters.enumerated() {
            acc[i] += e.rate * (t1 - t0)
            let n = Int(acc[i]); acc[i] -= Double(n)
            guard n > 0 else { continue }
            let w = e.w * s, h = e.h * s * waveThick
            let cx = e.x * W, cy = waveCenter(e.followX, waveTime) * H
            for _ in 0..<n {
                let born = t1 - Double.random(in: 0..<1) * (t1 - t0)
                let size = max(0, e.size * s * particleScale + Double.random(in: -1...1) * e.sizeVar * s * particleScale)
                let life = (5000 + Double(Int.random(in: -2000...2000))) / 1000
                let v = 50 * s
                var c = SIMD4<Float>(0, 0, 0, 0)
                for k in 0..<3 {
                    let byte = Self.base[k] * (1 - Self.variation[k]) + Double(Int.random(in: 0..<256)) * Self.variation[k]
                    c[k] = Float(UInt8(clamping: Int(byte))) / 255
                }
                c[3] = Float(UInt8(clamping: Int(alpha * 255 * (1 - alphaVar) + Double(Int.random(in: 0..<256)) * alphaVar))) / 255
                particles.append(Particle(
                    x: Float(cx - w / 2 + Double.random(in: 0..<1) * w),
                    y: Float(cy - h / 2 + Double.random(in: 0..<1) * h),
                    vx: Float(Double.random(in: -v...v)), vy: Float(Double.random(in: -v...v)),
                    size: Float(size), born: born, life: life, color: c))
            }
        }
    }

    mutating func cull(_ now: Double) {
        particles.removeAll { now - $0.born > $0.life }
    }

    /// Per-instance data for the particle shader: centre, size, vColor * fade * colortable(t)
    func instances(_ now: Double, colorTable: RGBAImage) -> [Float] {
        var out: [Float] = []
        out.reserveCapacity(particles.count * 8)
        for p in particles {
            let age = now - p.born
            let t = age / p.life
            guard t >= 0, t <= 1 else { continue }
            let fade = opacity[min(63, Int(floor(t * 64)))]
            let size = max(p.size, 3)   // Qt: sizes under 3 look jittery, so they're raised to 3
            guard p.size > 0 else { continue }
            let col = p.color * fade * colorTable.sampleRow(t)
            out += [p.x + p.vx * Float(age), p.y + p.vy * Float(age), size, 0, col.x, col.y, col.z, col.w]
        }
        return out
    }
}

// MARK: - Renderer

final class Shared {
    static let shared = Shared()
    let device: MTLDevice
    let queue: MTLCommandQueue
    let composite: MTLRenderPipelineState
    let particle: MTLRenderPipelineState
    let sampler: MTLSamplerState
    let day: MTLTexture, night: MTLTexture, halo: MTLTexture, custom: MTLTexture
    let colorTable = RGBAImage("colortable")
    let opacitySparkle = RGBAImage("opacity_sparkle").alphaTable64()
    let opacityBokeh = RGBAImage("opacity_bokeh").alphaTable64()

    private init() {
        device = MTLCreateSystemDefaultDevice()!
        queue = device.makeCommandQueue()!
        let src = try! String(contentsOf: Bundle.main.url(forResource: "Shaders", withExtension: "metal")!, encoding: .utf8)
        let lib = try! device.makeLibrary(source: src, options: nil)

        let c = MTLRenderPipelineDescriptor()
        c.vertexFunction = lib.makeFunction(name: "fsVert")
        c.fragmentFunction = lib.makeFunction(name: "compositeFrag")
        c.colorAttachments[0].pixelFormat = .bgra8Unorm
        composite = try! device.makeRenderPipelineState(descriptor: c)

        let p = MTLRenderPipelineDescriptor()
        p.vertexFunction = lib.makeFunction(name: "particleVert")
        p.fragmentFunction = lib.makeFunction(name: "particleFrag")
        let a = p.colorAttachments[0]!
        a.pixelFormat = .rgba8Unorm
        a.isBlendingEnabled = true          // Qt scene graph blending: premultiplied "over"
        a.sourceRGBBlendFactor = .one; a.destinationRGBBlendFactor = .oneMinusSourceAlpha
        a.sourceAlphaBlendFactor = .one; a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        particle = try! device.makeRenderPipelineState(descriptor: p)

        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear; sd.magFilter = .linear
        sd.sAddressMode = .clampToEdge; sd.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: sd)!

        day = RGBAImage("Day").texture(device)
        night = RGBAImage("Night").texture(device)
        halo = RGBAImage("halo_6").texture(device)
        custom = RGBAImage("Wallpaper").texture(device)
    }
}

final class Renderer: NSObject, MTKViewDelegate {
    let g = Shared.shared
    var time = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 3600)  // don't always start at the same frame
    var last: CFTimeInterval = 0
    var warmed = false
    var sparkleLayer: MTLTexture?, bokehLayer: MTLTexture?

    var sparkles = ParticleGroup(
        emitters: [30, 25, 22, 18, 18, 22, 25, 30].enumerated().map { i, rate in
            let x = Double(2 * i + 1) / 16
            return EmitterSpec(x: x, followX: x, w: 480, h: 480, rate: rate, size: 15, sizeVar: 3)
        },
        alpha: 1, alphaVar: 0, opacity: Shared.shared.opacitySparkle)

    var bokeh = ParticleGroup(
        emitters: [(1, 3, 2.2), (3, 3, 1.3), (5, 5, 0.5), (7, 7, 0.2), (9, 9, 0.2), (11, 11, 0.2), (13, 13, 0.4), (15, 15, 0.9)].map {
            EmitterSpec(x: $0.0 / 16, followX: $0.1 / 16, w: 480, h: 400, rate: $0.2, size: 80, sizeVar: 12)
        },
        alpha: 0.62, alphaVar: 0.12, opacity: Shared.shared.opacityBokeh)

    func resetClock() { last = 0 }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    private func layer(_ existing: MTLTexture?, _ w: Int, _ h: Int) -> MTLTexture {
        if let t = existing, t.width == w, t.height == h { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        return g.device.makeTexture(descriptor: d)!
    }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = last == 0 ? 1.0 / 60 : min(now - last, 0.1)
        last = now
        let W = Double(view.bounds.width), H = Double(view.bounds.height)
        guard W > 0, H > 0 else { return }
        step(dt, W, H)
        guard let drawable = view.currentDrawable, let cmd = g.queue.makeCommandBuffer() else { return }
        encode(cmd, target: drawable.texture, W, H)
        cmd.present(drawable)
        cmd.commit()
    }

    func step(_ dt: Double, _ W: Double, _ H: Double) {
        if !warmed {
            // Start with the sparkles already in flight rather than an empty wave
            warmed = true
            var t = time - 8
            while t < time {
                sparkles.emit(from: t, to: t + 1.0 / 30, waveTime: t, width: W, height: H)
                bokeh.emit(from: t, to: t + 1.0 / 30, waveTime: t, width: W, height: H)
                t += 1.0 / 30
            }
        }
        let t0 = time
        time += dt
        sparkles.emit(from: t0, to: time, waveTime: time, width: W, height: H)
        bokeh.emit(from: t0, to: time, waveTime: time, width: W, height: H)
        sparkles.cull(time); bokeh.cull(time)
    }

    func encode(_ cmd: MTLCommandBuffer, target: MTLTexture, _ W: Double, _ H: Double) {
        let pw = target.width, ph = target.height
        sparkleLayer = layer(sparkleLayer, pw, ph)
        bokehLayer = layer(bokehLayer, pw, ph)

        var viewSize = SIMD2<Float>(Float(W), Float(H))
        for (group, layerTex) in [(sparkles, sparkleLayer!), (bokeh, bokehLayer!)] {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = layerTex
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            rp.colorAttachments[0].storeAction = .store
            let enc = cmd.makeRenderCommandEncoder(descriptor: rp)!
            let data = group.instances(time, colorTable: g.colorTable)
            if !data.isEmpty, let buf = g.device.makeBuffer(bytes: data, length: data.count * 4) {
                enc.setRenderPipelineState(g.particle)
                enc.setVertexBuffer(buf, offset: 0, index: 0)
                enc.setVertexBytes(&viewSize, length: 8, index: 1)
                enc.setFragmentTexture(g.halo, index: 0)
                enc.setFragmentSamplerState(g.sampler, index: 0)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: data.count / 8)
            }
            enc.endEncoding()
        }

        let s = Float(H / 2160)
        var u: [Float] = [
            1, 1, 1, 1,                      // tint (white)
            Float(time), Float(freqC), freqT,
            Float(Settings.month), Settings.night ? 1 : 0,
            Float(1 / H),                    // texelY
            1.32, 0.43,                      // sparkleGain, bokehGain
            Float(1 / W), Float(1 / H),      // texel
            6 * s * Float(particleScale),    // blurPx
            Float(waveMid), Float(waveAmp), Float(waveThick),
            0, 0,
        ]
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        let enc = cmd.makeRenderCommandEncoder(descriptor: rp)!
        enc.setRenderPipelineState(g.composite)
        enc.setFragmentBytes(&u, length: u.count * 4, index: 0)
        enc.setFragmentTexture(g.day, index: 0)
        enc.setFragmentTexture(g.night, index: 1)
        enc.setFragmentTexture(sparkleLayer, index: 2)
        enc.setFragmentTexture(bokehLayer, index: 3)
        enc.setFragmentTexture(g.custom, index: 4)
        enc.setFragmentSamplerState(g.sampler, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }
}

/// `XMBWallpaper --snapshot out.png [width height scale]`: render one frame offscreen, for checking the port.
func snapshot(_ args: [String]) {
    let out = args[0]
    let W = Double(args.count > 1 ? args[1] : "1512")!, H = Double(args.count > 2 ? args[2] : "982")!
    let scale = Double(args.count > 3 ? args[3] : "2")!
    let r = Renderer()
    for _ in 0..<60 { r.step(1.0 / 60, W, H) }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(W * scale), height: Int(H * scale), mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]
    let tex = r.g.device.makeTexture(descriptor: d)!
    let cmd = r.g.queue.makeCommandBuffer()!
    r.encode(cmd, target: tex, W, H)
    cmd.commit(); cmd.waitUntilCompleted()
    let bpr = tex.width * 4
    var px = [UInt8](repeating: 0, count: bpr * tex.height)
    tex.getBytes(&px, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, tex.width, tex.height), mipmapLevel: 0)
    let ctx = CGContext(data: &px, width: tex.width, height: tex.height, bitsPerComponent: 8, bytesPerRow: bpr,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    print("wrote \(out) (\(r.sparkles.particles.count) sparkles, \(r.bokeh.particles.count) bokeh)")
}

// MARK: - Settings

enum Settings {
    static let d = UserDefaults.standard
    /// -1 = colours from the Mac's previous wallpaper (default), 0 = follow the current month
    /// like a real PS3, otherwise a fixed month 1-12
    static var monthChoice: Int {
        get { d.object(forKey: "month") == nil ? -1 : d.integer(forKey: "month") }
        set { d.set(newValue, forKey: "month") }
    }
    /// What the shader gets: 0 = wallpaper colours, otherwise the PS3 month 1-12
    static var month: Int {
        switch monthChoice {
        case -1: return 0
        case 0: return Calendar.current.component(.month, from: Date())
        default: return monthChoice
        }
    }
    static var night: Bool {
        get { d.bool(forKey: "night") }
        set { d.set(newValue, forKey: "night") }
    }
}

// MARK: - Windows and menu

final class WallpaperWindow: NSWindow {
    let renderer = Renderer()
    let mtk: MTKView

    init(screen: NSScreen) {
        mtk = MTKView(frame: CGRect(origin: .zero, size: screen.frame.size), device: Shared.shared.device)
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        isOpaque = true
        hasShadow = false
        backgroundColor = .black
        isReleasedWhenClosed = false

        mtk.colorPixelFormat = .bgra8Unorm
        mtk.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        mtk.framebufferOnly = true
        mtk.preferredFramesPerSecond = 60
        mtk.delegate = renderer
        mtk.autoresizingMask = [.width, .height]
        contentView = mtk
        setFrame(screen.frame, display: true)

        // Pause while nothing of it is visible (covered, full-screen apps, display asleep)
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: self, queue: .main) { [weak self] _ in
            guard let self else { return }
            let visible = self.occlusionState.contains(.visible)
            if visible && self.mtk.isPaused { self.renderer.resetClock() }
            self.mtk.isPaused = !visible
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var windows: [WallpaperWindow] = []
    var status: NSStatusItem!
    let monthNames = DateFormatter().monthSymbols!

    func applicationDidFinishLaunching(_ n: Notification) {
        rebuildWindows()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.rebuildWindows()
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "XMB Wallpaper")
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
    }

    func rebuildWindows() {
        windows.forEach { $0.orderOut(nil); $0.close() }
        windows = NSScreen.screens.map { s in
            let w = WallpaperWindow(screen: s)
            w.orderBack(nil)
            return w
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let monthItem = NSMenuItem(title: "Colour", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let mac = NSMenuItem(title: "Mac Wallpaper Blue", action: #selector(pickMonth(_:)), keyEquivalent: "")
        mac.tag = -1; mac.target = self; mac.state = Settings.monthChoice == -1 ? .on : .off
        sub.addItem(mac)
        let auto = NSMenuItem(title: "Current Month (\(monthNames[Calendar.current.component(.month, from: Date()) - 1]))",
                              action: #selector(pickMonth(_:)), keyEquivalent: "")
        auto.tag = 0; auto.target = self; auto.state = Settings.monthChoice == 0 ? .on : .off
        sub.addItem(auto)
        sub.addItem(.separator())
        for (i, name) in monthNames.enumerated() {
            let it = NSMenuItem(title: name, action: #selector(pickMonth(_:)), keyEquivalent: "")
            it.tag = i + 1; it.target = self; it.state = Settings.monthChoice == i + 1 ? .on : .off
            sub.addItem(it)
        }
        monthItem.submenu = sub
        menu.addItem(monthItem)

        let night = NSMenuItem(title: "Night Colours", action: #selector(toggleNight), keyEquivalent: "")
        night.target = self; night.state = Settings.night ? .on : .off
        menu.addItem(night)
        menu.addItem(.separator())

        let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self; login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit XMB Wallpaper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc func pickMonth(_ sender: NSMenuItem) { Settings.monthChoice = sender.tag }
    @objc func toggleNight() { Settings.night.toggle() }
    @objc func toggleLogin() {
        let svc = SMAppService.mainApp
        do {
            if svc.status == .enabled { try svc.unregister() } else { try svc.register() }
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn't change Open at Login"
            a.informativeText = error.localizedDescription
            a.runModal()
        }
    }
}

if let i = CommandLine.arguments.firstIndex(of: "--snapshot") {
    snapshot(Array(CommandLine.arguments[(i + 1)...]))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
