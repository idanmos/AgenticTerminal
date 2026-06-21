import AppKit
import SwiftTerm
import SwiftUI

struct EmbeddedTerminalView: NSViewRepresentable {
    let runtime: TerminalRuntime
    var autoStart = true

    func makeNSView(context: Context) -> TerminalContainerView {
        let view = TerminalContainerView()
        view.bind(runtime: runtime, autoStart: autoStart)
        return view
    }

    func updateNSView(_ nsView: TerminalContainerView, context: Context) {
        nsView.bind(runtime: runtime, autoStart: autoStart)
    }

    static func dismantleNSView(_ nsView: TerminalContainerView, coordinator: ()) {
        nsView.cleanup()
    }
}

/// Hosts a SwiftTerm `TerminalView` and bridges it to a `TerminalRuntime`:
/// raw PTY bytes are fed in for full VT/ANSI rendering, and user keystrokes / resizes
/// are routed back out to the runtime's PTY.
@MainActor
final class TerminalContainerView: NSView, @preconcurrency TerminalViewDelegate {
    private let terminalView: TerminalView
    private weak var runtime: TerminalRuntime?
    private var rawObserverToken: UUID?
    private var currentRuntimeID: TerminalRuntime.ID?

    override init(frame frameRect: NSRect) {
        terminalView = TerminalView(frame: frameRect)
        super.init(frame: frameRect)
        configureView()
    }

    required init?(coder: NSCoder) {
        terminalView = TerminalView(frame: .zero)
        super.init(coder: coder)
        configureView()
    }

    private func configureView() {
        wantsLayer = true
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        terminalView.terminalDelegate = self
        terminalView.configureNativeColors()
        addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.topAnchor.constraint(equalTo: topAnchor),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor),
            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    func bind(runtime: TerminalRuntime, autoStart: Bool) {
        if currentRuntimeID == runtime.id {
            if autoStart { runtime.startIfNeeded() }
            return
        }

        if let rawObserverToken {
            self.runtime?.removeRawObserver(rawObserverToken)
        }

        self.runtime = runtime
        currentRuntimeID = runtime.id

        // Reset the emulator (ESC c) before replaying the new session's scrollback.
        terminalView.feed(text: "\u{1B}c")

        rawObserverToken = runtime.addRawObserver { [weak self] bytes in
            self?.terminalView.feed(byteArray: bytes[...])
        }

        if autoStart { runtime.startIfNeeded() }
        focusTerminal()
    }

    func cleanup() {
        if let rawObserverToken {
            runtime?.removeRawObserver(rawObserverToken)
            self.rawObserverToken = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusTerminal()
    }

    override func mouseDown(with event: NSEvent) {
        focusTerminal()
        super.mouseDown(with: event)
    }

    private func focusTerminal() {
        guard window != nil else { return }
        window?.makeFirstResponder(terminalView)
    }

    // MARK: - TerminalViewDelegate

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        runtime?.write(String(decoding: data, as: UTF8.self))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        runtime?.resize(cols: newCols, rows: newRows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {}

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func scrolled(source: TerminalView, position: Double) {}

    func clipboardCopy(source: TerminalView, content: Data) {
        guard let string = String(data: content, encoding: .utf8) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

final class PTYProcess: @unchecked Sendable {
    private let session: TerminalSession
    private let onOutput: @Sendable ([UInt8]) -> Void
    private let onExit: @Sendable () -> Void
    private let lock = NSLock()
    private var masterFileDescriptor: Int32 = -1
    private var childPID: pid_t = -1
    private var lastSize: (cols: Int, rows: Int)?
    private var isTerminating = false
    private let readQueue = DispatchQueue(label: "agentic-terminal.pty.read", qos: .userInitiated)

    var processGroupID: pid_t? {
        lock.lock()
        defer { lock.unlock() }
        return childPID > 0 ? childPID : nil
    }

    init(session: TerminalSession, onOutput: @escaping @Sendable ([UInt8]) -> Void, onExit: @escaping @Sendable () -> Void = {}) {
        self.session = session
        self.onOutput = onOutput
        self.onExit = onExit
    }

    deinit {
        terminate()
    }

    func start() {
        lock.lock()
        // `isTerminating` stays true until the read loop fully tears down, so a second start()
        // can't forkpty a fresh child while the previous one is still draining (double-spawn).
        let shouldStart = masterFileDescriptor == -1 && !isTerminating
        lock.unlock()
        guard shouldStart else { return }

        // PARENT: build everything the child needs as C strings BEFORE forking. forkpty forks a
        // multithreaded process; in the child only the calling thread survives, so any lock another
        // thread held at fork time (malloc arena, environ) is frozen forever. The child must
        // therefore call ONLY async-signal-safe primitives - no Swift allocation, no setenv, no
        // string interpolation, no Foundation. All of that work happens here, in the parent.
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let argumentStrings = session.profile == .terminal
            ? [shell, "-l"]
            : [shell, "-lc", session.embeddedCommand]

        var environment = ProcessInfo.processInfo.environment
        for (key, value) in session.profile.environment { environment[key] = value }
        let environmentStrings = environment.map { "\($0.key)=\($0.value)" }

        let cShell = strdup(shell)
        let cCwd = strdup(session.cwd.path)
        let cArgv = Self.makeCStringArray(argumentStrings)
        let cEnvp = Self.makeCStringArray(environmentStrings)
        let cFailure = strdup("agentic-terminal: failed to launch shell\n")
        let cFailureLength = cFailure.map { strlen($0) } ?? 0

        defer {
            free(cShell)
            free(cCwd)
            free(cFailure)
            Self.freeCStringArray(cArgv)
            Self.freeCStringArray(cEnvp)
        }

        var master: Int32 = -1
        let pid = forkpty(&master, nil, nil, nil)

        if pid == 0 {
            // CHILD: async-signal-safe only. The C buffers were copied into this address space by
            // fork; we just pass the raw pointers (no ARC, no bridging) to execve.
            setpgid(0, 0)
            if let cCwd { _ = chdir(cCwd) }
            if let cShell { _ = execve(cShell, cArgv, cEnvp) }
            if let cFailure { _ = Darwin.write(2, cFailure, cFailureLength) }
            _exit(127)
        } else if pid > 0 {
            lock.lock()
            childPID = pid
            masterFileDescriptor = master
            lock.unlock()
            startReading()
        } else {
            onOutput(Array("Failed to start embedded terminal: forkpty failed.\n".utf8))
        }
    }

    /// Builds a NULL-terminated C string array (argv/envp) using heap allocations made entirely in
    /// the parent, so the forked child only ever reads them.
    private static func makeCStringArray(_ strings: [String]) -> UnsafeMutablePointer<UnsafeMutablePointer<CChar>?> {
        let array = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>.allocate(capacity: strings.count + 1)
        for (offset, string) in strings.enumerated() {
            array[offset] = strdup(string)
        }
        array[strings.count] = nil
        return array
    }

    private static func freeCStringArray(_ array: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) {
        var index = 0
        while let element = array[index] {
            free(element)
            index += 1
        }
        array.deallocate()
    }

    func write(_ input: String) {
        lock.lock()
        let descriptor = masterFileDescriptor
        lock.unlock()
        guard descriptor >= 0, let data = input.data(using: .utf8) else { return }
        data.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            _ = Darwin.write(descriptor, baseAddress, data.count)
        }
    }

    func resize(cols: Int, rows: Int) {
        let normalizedSize = (cols: max(1, cols), rows: max(1, rows))
        lock.lock()
        guard lastSize?.cols != normalizedSize.cols || lastSize?.rows != normalizedSize.rows else {
            lock.unlock()
            return
        }
        lastSize = normalizedSize
        let descriptor = masterFileDescriptor
        lock.unlock()

        guard descriptor >= 0 else { return }

        var windowSize = winsize(
            ws_row: UInt16(normalizedSize.rows),
            ws_col: UInt16(normalizedSize.cols),
            ws_xpixel: 0,
            ws_ypixel: 0
        )
        _ = ioctl(descriptor, TIOCSWINSZ, &windowSize)
    }

    func terminate() {
        lock.lock()
        if isTerminating {
            lock.unlock()
            return
        }
        let pid = childPID
        childPID = -1
        masterFileDescriptor = -1
        isTerminating = true
        lock.unlock()

        if pid > 0 {
            _ = kill(-pid, SIGHUP)
            _ = kill(pid, SIGHUP)
            _ = kill(-pid, SIGTERM)
            _ = kill(pid, SIGTERM)
            Self.escalateTermination(pid: pid, attemptsRemaining: 5)
        }
    }

    /// Re-checks the child and escalates to SIGKILL until it is gone, mirroring cmux's repeating
    /// termination timer (a one-shot SIGKILL can miss a child still winding down). Bounded so a
    /// never-reaped zombie can't spin forever, and dispatched async so it never blocks the caller.
    private static func escalateTermination(pid: pid_t, attemptsRemaining: Int) {
        guard attemptsRemaining > 0 else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            guard kill(pid, 0) == 0 else { return }   // already exited -> nothing left to kill
            _ = kill(-pid, SIGKILL)
            _ = kill(pid, SIGKILL)
            escalateTermination(pid: pid, attemptsRemaining: attemptsRemaining - 1)
        }
    }

    private func startReading() {
        lock.lock()
        let descriptor = masterFileDescriptor
        lock.unlock()
        guard descriptor >= 0 else { return }

        readQueue.async { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 16_384)

            while true {
                let byteCount = Darwin.read(descriptor, &buffer, buffer.count)
                if byteCount <= 0 { break }

                self?.onOutput(Array(buffer[0..<byteCount]))
            }
            self?.closeDescriptor(descriptor)
            self?.onExit()
        }
    }

    /// Clears the descriptor field and closes the fd as a single locked step, so no other thread
    /// can observe a stale-but-non-negative descriptor and direct a write/resize at a recycled fd.
    private func closeDescriptor(_ descriptor: Int32) {
        lock.lock()
        if masterFileDescriptor == descriptor {
            masterFileDescriptor = -1
        }
        Darwin.close(descriptor)
        childPID = -1
        isTerminating = false
        lock.unlock()
    }
}

#Preview {
    EmbeddedTerminalView(runtime: TerminalRuntime(session: .preview), autoStart: false)
        .frame(width: 600, height: 360)
}
