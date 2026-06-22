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
        preparePlatformEnvironment()
        let result = ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv)
        guard result == GHOSTTY_SUCCESS else {
            throw RuntimeError.initFailed(result)
        }
        backendInitialized = true
    }

    private static func loadDefaultConfig(into config: ghostty_config_t?) {
        guard let config else { return }
        preparePlatformEnvironment()
        ensurePlatformConfig()
        ghostty_config_load_default_files(config)

        #if os(iOS)
        let fallbackConfig = """
        scrollback-limit = 2000000
        font-family = Menlo
        font-size = 10
        window-padding-balance = false
        window-padding-x = 0
        window-padding-y = 0
        cursor-style = bar
        cursor-style-blink = true
        background = #000000
        foreground = #d6d6d6
        selection-background = #4a4a4a
        selection-foreground = #ffffff
        """
        #else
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
        #endif

        loadInlineConfig(fallbackConfig, into: config, name: "agentic-ghostty")
    }

    private static func loadInlineConfig(_ contents: String, into config: ghostty_config_t?, name: String) {
        guard let config else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(ProcessInfo.processInfo.processIdentifier).conf")
        do {
            try contents.write(to: url, atomically: true, encoding: .utf8)
            url.path.withCString { ghostty_config_load_file(config, $0) }
            try? FileManager.default.removeItem(at: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func preparePlatformEnvironment() {
        #if os(iOS)
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return
        }
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        setenv("XDG_CONFIG_HOME", appSupport.path, 1)
        setenv("HOME", appSupport.path, 0)
        setenv("LANG", "en_US.UTF-8", 0)
        #endif
    }

    private static func ensurePlatformConfig() {
        #if os(iOS)
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return
        }
        let configDirectory = appSupport.appendingPathComponent("ghostty", isDirectory: true)
        let configFile = configDirectory.appendingPathComponent("config")
        guard !FileManager.default.fileExists(atPath: configFile.path) else { return }

        let contents = """
        scrollback-limit = 2000000
        font-family = Menlo
        font-size = 10
        window-padding-balance = false
        window-padding-x = 0
        window-padding-y = 0
        cursor-style = bar
        cursor-style-blink = true
        background = #000000
        foreground = #d6d6d6
        selection-background = #4a4a4a
        selection-foreground = #ffffff
        """

        do {
            try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
            try contents.write(to: configFile, atomically: true, encoding: .utf8)
        } catch {
            try? FileManager.default.removeItem(at: configFile)
        }
        #endif
    }
}

@MainActor
final class GhosttySurfaceRenderer {
    private weak var hostObject: AnyObject?
    nonisolated(unsafe) private var surface: ghostty_surface_t?
    private let fontSize: Float
    private let forwardsOutputGeneratedInput: Bool
    private let inputHandler: (Data) -> Void
    private var lastPixelSize: (width: UInt32, height: UInt32)?
    private var isProcessingOutput = false

    init(
        hostObject: AnyObject,
        fontSize: Float = 12,
        forwardsOutputGeneratedInput: Bool = true,
        inputHandler: @escaping (Data) -> Void
    ) {
        self.hostObject = hostObject
        self.fontSize = fontSize
        self.forwardsOutputGeneratedInput = forwardsOutputGeneratedInput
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
        isProcessingOutput = true
        defer { isProcessingOutput = false }
        data.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            ghostty_surface_process_output(surface, baseAddress.assumingMemoryBound(to: CChar.self), UInt(data.count))
        }
        ghostty_surface_render_now(surface)
    }

    func setFocus(_ focused: Bool) {
        createSurfaceIfNeeded()
        guard let surface else { return }
        ghostty_surface_set_focus(surface, focused)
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
        createSurfaceIfNeeded()
        guard let surface else { return }
        text.withCString { pointer in
            ghostty_surface_text(surface, pointer, UInt(text.utf8.count))
        }
        ghostty_surface_render_now(surface)
    }

    func sendCommittedText(_ text: String) {
        guard !text.isEmpty else { return }
        createSurfaceIfNeeded()
        guard let surface else { return }
        text.withCString { pointer in
            ghostty_surface_text_input(surface, pointer, UInt(text.utf8.count))
        }
        ghostty_surface_render_now(surface)
    }

    func readSelection() -> String? {
        createSurfaceIfNeeded()
        guard let surface, ghostty_surface_has_selection(surface) else { return nil }
        var text = ghostty_text_s()
        guard ghostty_surface_read_selection(surface, &text) else { return nil }
        defer { ghostty_surface_free_text(surface, &text) }
        guard let rawText = text.text, text.text_len > 0 else { return nil }
        let data = Data(bytes: rawText, count: Int(text.text_len))
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func clearSelection() -> Bool {
        createSurfaceIfNeeded()
        guard let surface else { return false }
        let cleared = ghostty_surface_clear_selection(surface)
        ghostty_surface_render_now(surface)
        return cleared
    }

    @discardableResult
    func sendKey(keyCode: UInt32, text: String?, unshiftedCodepoint: UInt32, mods: GhosttyInputModifiers, isRepeat: Bool) -> Bool {
        createSurfaceIfNeeded()
        guard let surface else { return false }
        var key = ghostty_input_key_s()
        key.action = isRepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS
        key.mods = mods.ghosttyValue
        key.consumed_mods = consumedMods(from: mods).ghosttyValue
        key.keycode = keyCode
        key.unshifted_codepoint = unshiftedCodepoint
        key.composing = false

        let handled: Bool
        if let text, !text.isEmpty {
            handled = text.withCString { pointer in
                key.text = pointer
                return ghostty_surface_key(surface, key)
            }
        } else {
            key.text = nil
            handled = ghostty_surface_key(surface, key)
        }
        ghostty_surface_render_now(surface)
        return handled
    }

    func sendKeyUp(keyCode: UInt32, mods: GhosttyInputModifiers) {
        createSurfaceIfNeeded()
        guard let surface else { return }
        var key = ghostty_input_key_s()
        key.action = GHOSTTY_ACTION_RELEASE
        key.mods = mods.ghosttyValue
        key.consumed_mods = GHOSTTY_MODS_NONE
        key.keycode = keyCode
        key.text = nil
        key.unshifted_codepoint = 0
        key.composing = false
        _ = ghostty_surface_key(surface, key)
        ghostty_surface_render_now(surface)
    }

    func mouseMoved(x: CGFloat, y: CGFloat, mods: GhosttyInputModifiers) {
        createSurfaceIfNeeded()
        guard let surface else { return }
        ghostty_surface_mouse_pos(surface, Double(x), Double(y), mods.ghosttyValue)
        ghostty_surface_render_now(surface)
    }

    @discardableResult
    func mouseButton(_ button: GhosttyMouseButton, pressed: Bool, mods: GhosttyInputModifiers) -> Bool {
        createSurfaceIfNeeded()
        guard let surface else { return false }
        let handled = ghostty_surface_mouse_button(
            surface,
            pressed ? GHOSTTY_MOUSE_PRESS : GHOSTTY_MOUSE_RELEASE,
            button.ghosttyValue,
            mods.ghosttyValue
        )
        ghostty_surface_render_now(surface)
        return handled
    }

    func mouseScrolled(deltaX: CGFloat, deltaY: CGFloat) {
        createSurfaceIfNeeded()
        guard let surface else { return }
        ghostty_surface_mouse_scroll(surface, Double(deltaX), Double(deltaY), 0)
        ghostty_surface_render_now(surface)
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
            guard renderer.forwardsOutputGeneratedInput || !renderer.isProcessingOutput else { return }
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

    private func consumedMods(from mods: GhosttyInputModifiers) -> GhosttyInputModifiers {
        var consumed: GhosttyInputModifiers = []
        if mods.contains(.shift) { consumed.insert(.shift) }
        if mods.contains(.alt) { consumed.insert(.alt) }
        return consumed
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

struct GhosttyInputModifiers: OptionSet {
    let rawValue: UInt32

    static let shift = GhosttyInputModifiers(rawValue: GHOSTTY_MODS_SHIFT.rawValue)
    static let control = GhosttyInputModifiers(rawValue: GHOSTTY_MODS_CTRL.rawValue)
    static let alt = GhosttyInputModifiers(rawValue: GHOSTTY_MODS_ALT.rawValue)
    static let command = GhosttyInputModifiers(rawValue: GHOSTTY_MODS_SUPER.rawValue)
    static let caps = GhosttyInputModifiers(rawValue: GHOSTTY_MODS_CAPS.rawValue)
    static let numeric = GhosttyInputModifiers(rawValue: GHOSTTY_MODS_NUM.rawValue)

    var ghosttyValue: ghostty_input_mods_e {
        ghostty_input_mods_e(rawValue: rawValue)
    }
}

enum GhosttyMouseButton {
    case left
    case right
    case middle

    var ghosttyValue: ghostty_input_mouse_button_e {
        switch self {
        case .left:
            return GHOSTTY_MOUSE_LEFT
        case .right:
            return GHOSTTY_MOUSE_RIGHT
        case .middle:
            return GHOSTTY_MOUSE_MIDDLE
        }
    }
}
#endif
