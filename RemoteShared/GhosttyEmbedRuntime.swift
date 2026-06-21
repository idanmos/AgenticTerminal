import Foundation

#if canImport(GhosttyKit) && (os(macOS) || os(iOS))
import GhosttyKit

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

@MainActor
final class GhosttyEmbedRuntime {
    enum RuntimeError: LocalizedError {
        case initFailed(Int32)
        case appCreationFailed

        var errorDescription: String? {
            switch self {
            case .initFailed(let code):
                return "Ghostty initialization failed (\(code))."
            case .appCreationFailed:
                return "Ghostty app creation failed."
            }
        }
    }

    private static var backendInitialized = false
    private static var cached: Result<GhosttyEmbedRuntime, Error>?

    nonisolated(unsafe) private var appHandle: ghostty_app_t?
    nonisolated(unsafe) private var configHandle: ghostty_config_t?

    var app: ghostty_app_t? { appHandle }

    static func shared() throws -> GhosttyEmbedRuntime {
        if let cached {
            return try cached.get()
        }
        let result = Result { try GhosttyEmbedRuntime() }
        cached = result
        return try result.get()
    }

    private init() throws {
        try Self.initializeBackendIfNeeded()

        let config = ghostty_config_new()
        Self.loadDefaultConfig(into: config)
        ghostty_config_finalize(config)

        var runtimeConfig = ghostty_runtime_config_s()
        runtimeConfig.userdata = nil
        runtimeConfig.supports_selection_clipboard = false
        runtimeConfig.wakeup_cb = { _ in
            Task { @MainActor in
                try? GhosttyEmbedRuntime.shared().tick()
            }
        }
        runtimeConfig.action_cb = { _, _, _ in false }
        runtimeConfig.read_clipboard_cb = { _, _, _ in false }
        runtimeConfig.confirm_read_clipboard_cb = { _, _, _, _ in }
        runtimeConfig.write_clipboard_cb = { _, _, _, _, _ in }
        runtimeConfig.close_surface_cb = { _, _ in }

        guard let app = ghostty_app_new(&runtimeConfig, config) else {
            ghostty_config_free(config)
            throw RuntimeError.appCreationFailed
        }

        configHandle = config
        appHandle = app
    }

    deinit {
        if let appHandle {
            ghostty_app_free(appHandle)
        }
        if let configHandle {
            ghostty_config_free(configHandle)
        }
    }

    func tick() {
        guard let appHandle else { return }
        ghostty_app_tick(appHandle)
    }

    private static func initializeBackendIfNeeded() throws {
        guard !backendInitialized else { return }
        let result = ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv)
        guard result == GHOSTTY_SUCCESS else {
            throw RuntimeError.initFailed(result)
        }
        backendInitialized = true
    }

    private static func loadDefaultConfig(into config: ghostty_config_t?) {
        guard let config else { return }
        ghostty_config_load_default_files(config)

        let fallbackConfig = """
        font-family = Menlo
        font-size = 12
        window-padding-x = 0
        window-padding-y = 0
        cursor-style = bar
        background = #000000
        foreground = #d6d6d6
        selection-background = #4a4a4a
        selection-foreground = #ffffff
        """

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("agentic-ghostty-\(ProcessInfo.processInfo.processIdentifier).conf")
        do {
            try fallbackConfig.write(to: url, atomically: true, encoding: .utf8)
            url.path.withCString { ghostty_config_load_file(config, $0) }
            try? FileManager.default.removeItem(at: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

@MainActor
final class GhosttySurfaceRenderer {
    private weak var hostObject: AnyObject?
    nonisolated(unsafe) private var surface: ghostty_surface_t?
    private let fontSize: Float
    private let inputHandler: (Data) -> Void
    private var lastPixelSize: (width: UInt32, height: UInt32)?

    init(hostObject: AnyObject, fontSize: Float = 12, inputHandler: @escaping (Data) -> Void) {
        self.hostObject = hostObject
        self.fontSize = fontSize
        self.inputHandler = inputHandler
        createSurfaceIfNeeded()
    }

    deinit {
        if let surface {
            ghostty_surface_free(surface)
        }
    }

    func reset() {
        if let surface {
            ghostty_surface_free(surface)
        }
        surface = nil
        lastPixelSize = nil
        createSurfaceIfNeeded()
    }

    func processOutput(_ data: Data) {
        guard !data.isEmpty else { return }
        createSurfaceIfNeeded()
        guard let surface else { return }
        data.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            ghostty_surface_process_output(surface, baseAddress.assumingMemoryBound(to: CChar.self), UInt(data.count))
        }
        ghostty_surface_render_now(surface)
    }

    func setPixelSize(width: UInt32, height: UInt32, scale: CGFloat) -> (cols: Int, rows: Int)? {
        guard width > 0, height > 0 else { return nil }
        createSurfaceIfNeeded()
        guard let surface else { return nil }
        if lastPixelSize?.width != width || lastPixelSize?.height != height {
            ghostty_surface_set_content_scale(surface, Double(scale), Double(scale))
            ghostty_surface_set_size(surface, width, height)
            ghostty_surface_render_now(surface)
            lastPixelSize = (width, height)
        }
        let size = ghostty_surface_size(surface)
        return (Int(size.columns), Int(size.rows))
    }

    func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        let data = Data(text.utf8)
        inputHandler(data)
    }

    private func createSurfaceIfNeeded() {
        guard surface == nil, let hostObject else { return }
        guard let app = try? GhosttyEmbedRuntime.shared().app else { return }

        var config = ghostty_surface_config_new()
        config.userdata = nil
        config.scale_factor = Double(currentScale(for: hostObject))
        config.font_size = fontSize
        config.context = GHOSTTY_SURFACE_CONTEXT_WINDOW
        config.io_mode = GHOSTTY_SURFACE_IO_MANUAL
        config.io_write_cb = { userdata, buffer, length in
            guard let userdata, let buffer, length > 0 else { return }
            let renderer = Unmanaged<GhosttySurfaceRenderer>.fromOpaque(userdata).takeUnretainedValue()
            renderer.inputHandler(Data(bytes: buffer, count: Int(length)))
        }
        config.io_write_userdata = Unmanaged.passUnretained(self).toOpaque()

        #if os(macOS)
        guard let view = hostObject as? NSView else { return }
        config.platform_tag = GHOSTTY_PLATFORM_MACOS
        config.platform = ghostty_platform_u(
            macos: ghostty_platform_macos_s(nsview: Unmanaged.passUnretained(view).toOpaque())
        )
        #elseif os(iOS)
        guard let view = hostObject as? UIView else { return }
        config.platform_tag = GHOSTTY_PLATFORM_IOS
        config.platform = ghostty_platform_u(
            ios: ghostty_platform_ios_s(uiview: Unmanaged.passUnretained(view).toOpaque())
        )
        #endif

        surface = ghostty_surface_new(app, &config)
    }

    private func currentScale(for hostObject: AnyObject) -> CGFloat {
        #if os(macOS)
        if let view = hostObject as? NSView {
            return view.window?.backingScaleFactor ?? view.layer?.contentsScale ?? NSScreen.main?.backingScaleFactor ?? 2
        }
        #elseif os(iOS)
        if let view = hostObject as? UIView {
            return view.window?.screen.scale ?? view.traitCollection.displayScale
        }
        #endif
        return 2
    }
}
#endif
