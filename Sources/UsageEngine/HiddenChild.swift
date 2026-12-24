#if os(Windows)
import Foundation
import WinSDK

struct HiddenRunResult: Equatable {
    var started: Bool
    var exitCode: Int32?
    var output: String
    var timedOut: Bool
}

/// A child with no window, in a job of its own. Ending the job ends every process the child started,
/// and the job ends with the engine, because only the engine holds its handle.
final class HiddenChild: @unchecked Sendable {
    static let outputLimit = 1_000_000
    static let readGrace: TimeInterval = 2
    // Larger than a whole conversation, so a write to a stuck child does not block.
    private static let inputBuffer: DWORD = 65536

    private static let killOnJobClose: DWORD = 0x2000
    private static let handleListAttribute: DWORD_PTR = 0x0002_0002
    private static let genericRead: DWORD = 0x8000_0000
    private static let genericWrite: DWORD = 0x4000_0000
    private static let stillActive: DWORD = 259
    private static let waitSignaled: DWORD = 0

    private let lock = NSLock()
    private var process: HANDLE?
    private var job: HANDLE?
    private var output: HANDLE?
    private var input: HANDLE?

    private init(process: HANDLE, job: HANDLE?, output: HANDLE?, input: HANDLE?) {
        self.process = process
        self.job = job
        self.output = output
        self.input = input
    }

    deinit { close() }

    /// Runs the child, ends its whole tree at the deadline or when it exits, and returns what it printed.
    static func run(executable: URL, arguments: [String], environment: [String: String]? = nil,
                    timeout: TimeInterval, captureOutput: Bool = false) async -> HiddenRunResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: runBlocking(executable: executable, arguments: arguments,
                                                           environment: environment, timeout: timeout,
                                                           captureOutput: captureOutput))
            }
        }
    }

    static func runBlocking(executable: URL, arguments: [String], environment: [String: String]?,
                            timeout: TimeInterval, captureOutput: Bool) -> HiddenRunResult {
        guard let child = start(executable: executable, arguments: arguments, environment: environment,
                                captureOutput: captureOutput) else {
            return HiddenRunResult(started: false, exitCode: nil, output: "", timedOut: false)
        }
        let collected = OutputBox()
        let finished = DispatchSemaphore(value: 0)
        if captureOutput {
            Thread {
                collected.set(child.readToEnd())
                finished.signal()
            }.start()
        }
        let exited = child.wait(timeout: timeout)
        let code = exited ? child.exitCode : nil
        child.endTree()
        if captureOutput { _ = finished.wait(timeout: .now() + readGrace) }
        return HiddenRunResult(started: true, exitCode: code,
                               output: String(decoding: collected.data, as: UTF8.self), timedOut: !exited)
    }

    /// With `pipeInput` the child's stdin stays open until `closeInput`, and what it writes to stderr is dropped.
    static func start(executable: URL, arguments: [String], environment: [String: String]?,
                      captureOutput: Bool, pipeInput: Bool = false) -> HiddenChild? {
        guard let command = commandLine(executable: windowsPath(executable), arguments: arguments,
                                        systemDirectory: systemDirectory()) else { return nil }
        var inheritable = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size),
                                              lpSecurityDescriptor: nil, bInheritHandle: true)
        var started = false
        var input: HANDLE?
        var inputEnd: HANDLE?
        var readEnd: HANDLE?
        var writeEnd: HANDLE?
        var errors: HANDLE?
        defer {
            for handle in [input, writeEnd, errors] { if let handle { CloseHandle(handle) } }
            if !started { for handle in [inputEnd, readEnd] { if let handle { CloseHandle(handle) } } }
        }
        if pipeInput {
            guard CreatePipe(&input, &inputEnd, &inheritable, inputBuffer), inputEnd != nil else { return nil }
            SetHandleInformation(inputEnd, DWORD(HANDLE_FLAG_INHERIT), 0)
            errors = openNul(genericWrite, &inheritable)
            guard errors != nil else { return nil }
        } else {
            input = openNul(genericRead, &inheritable)
        }
        guard let childInput = input else { return nil }
        if captureOutput {
            guard CreatePipe(&readEnd, &writeEnd, &inheritable, 0), readEnd != nil, writeEnd != nil else { return nil }
            SetHandleInformation(readEnd, DWORD(HANDLE_FLAG_INHERIT), 0)
        } else {
            writeEnd = openNul(genericWrite, &inheritable)
            guard writeEnd != nil else { return nil }
        }
        let job = makeJob()
        guard let process = createSuspended(command, input: childInput, output: writeEnd!, errors: errors, environment: environment) else {
            if let job { CloseHandle(job) }
            return nil
        }
        // Assigned while suspended, so nothing the child starts can miss the job.
        var assigned = job
        if let job, !AssignProcessToJobObject(job, process.process) {
            CloseHandle(job)
            assigned = nil
        }
        let child = HiddenChild(process: process.process, job: assigned, output: readEnd, input: inputEnd)
        started = true
        ResumeThread(process.thread)
        CloseHandle(process.thread)
        return child
    }

    /// The application and command line; nil when a batch file would need text that cmd.exe reads specially.
    static func commandLine(executable: String, arguments: [String], systemDirectory: String) -> (application: String, line: String)? {
        let lower = executable.lowercased()
        guard lower.hasSuffix(".cmd") || lower.hasSuffix(".bat") else {
            let line = ([executable] + arguments).map(SignInConsole.commandLineArgument).joined(separator: " ")
            return (executable, line)
        }
        let forbidden: Set<Character> = ["\"", "%", "\r", "\n", "\r\n", "\0"]
        guard !([executable] + arguments).contains(where: { $0.contains(where: forbidden.contains) }) else { return nil }
        let special: Set<Character> = [" ", "\t", "&", "|", "<", ">", "^", "(", ")", ",", ";", "=", "!"]
        let inner = (["\"\(executable)\""] + arguments.map { argument in
            argument.isEmpty || argument.contains(where: special.contains) ? "\"\(argument)\"" : argument
        }).joined(separator: " ")
        let shell = systemDirectory + "\\cmd.exe"
        return (shell, "\(SignInConsole.commandLineArgument(shell)) /d /v:off /s /c \"\(inner)\"")
    }

    func wait(timeout: TimeInterval) -> Bool {
        guard let process = currentProcess else { return true }
        let milliseconds = DWORD(min(max(timeout, 0) * 1000, Double(DWORD.max - 1)))
        return WaitForSingleObject(process, milliseconds) == Self.waitSignaled
    }

    var exitCode: Int32? {
        guard let process = currentProcess else { return nil }
        var code: DWORD = 0
        guard GetExitCodeProcess(process, &code), code != Self.stillActive else { return nil }
        return Int32(bitPattern: code)
    }

    /// Ends the child and everything it started.
    func endTree() {
        lock.lock(); defer { lock.unlock() }
        if let job {
            TerminateJobObject(job, 1)
        } else if let process {
            TerminateProcess(process, 1)
        }
    }

    /// Closing the job ends whatever still runs in it, as the engine's own exit does.
    func close() {
        lock.lock(); defer { lock.unlock() }
        if let job { CloseHandle(job) }
        if let process { CloseHandle(process) }
        if let output { CloseHandle(output) }
        if let input { CloseHandle(input) }
        job = nil
        process = nil
        output = nil
        input = nil
    }

    /// False when the child no longer reads.
    func write(_ data: Data) -> Bool {
        lock.lock()
        let handle = input
        lock.unlock()
        guard let handle else { return false }
        var rest = [UInt8](data)
        while !rest.isEmpty {
            var count: DWORD = 0
            let ok = rest.withUnsafeBytes { WriteFile(handle, $0.baseAddress, DWORD($0.count), &count, nil) }
            guard ok, count > 0 else { return false }
            rest.removeFirst(Int(count))
        }
        return true
    }

    func closeInput() {
        lock.lock(); defer { lock.unlock() }
        if let input { CloseHandle(input) }
        input = nil
    }

    private var currentProcess: HANDLE? {
        lock.lock(); defer { lock.unlock() }
        return process
    }

    private func readToEnd() -> Data {
        var data = Data()
        readOutput { chunk in
            if data.count < Self.outputLimit { data.append(chunk.prefix(Self.outputLimit - data.count)) }
        }
        return data
    }

    /// Blocks until everything that holds the output has ended.
    func readOutput(_ receive: (Data) -> Void) {
        lock.lock()
        let handle = output
        lock.unlock()
        guard let handle else { return }
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            var count: DWORD = 0
            let ok = buffer.withUnsafeMutableBytes { ReadFile(handle, $0.baseAddress, DWORD($0.count), &count, nil) }
            guard ok, count > 0 else { return }
            receive(Data(buffer.prefix(Int(count))))
        }
    }

    private static func makeJob() -> HANDLE? {
        guard let job = CreateJobObjectW(nil, nil) else { return nil }
        var limits = JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
        limits.BasicLimitInformation.LimitFlags = killOnJobClose
        guard SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits,
                                      DWORD(MemoryLayout<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>.size)) else {
            CloseHandle(job)
            return nil
        }
        return job
    }

    private static func openNul(_ access: DWORD, _ attributes: inout SECURITY_ATTRIBUTES) -> HANDLE? {
        let handle = "NUL".withCString(encodedAs: UTF16.self) {
            CreateFileW($0, access, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), &attributes, DWORD(OPEN_EXISTING), 0, nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        return handle
    }

    private static func createSuspended(_ command: (application: String, line: String), input: HANDLE, output: HANDLE, errors: HANDLE?,
                                        environment: [String: String]?) -> (process: HANDLE, thread: HANDLE)? {
        var size: SIZE_T = 0
        _ = InitializeProcThreadAttributeList(nil, 1, 0, &size)
        guard size > 0 else { return nil }
        let storage = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { storage.deallocate() }
        let attributes = LPPROC_THREAD_ATTRIBUTE_LIST(storage)
        guard InitializeProcThreadAttributeList(attributes, 1, 0, &size) else { return nil }
        defer { DeleteProcThreadAttributeList(attributes) }
        // Only these handles reach the child, never the engine's own stdin and stdout.
        let inherited = UnsafeMutablePointer<HANDLE?>.allocate(capacity: 3)
        defer { inherited.deallocate() }
        inherited[0] = input
        inherited[1] = output
        inherited[2] = errors
        guard UpdateProcThreadAttribute(attributes, 0, handleListAttribute, inherited,
                                        SIZE_T((errors == nil ? 2 : 3) * MemoryLayout<HANDLE?>.size), nil, nil) else { return nil }
        var startup = STARTUPINFOEXW()
        startup.StartupInfo.cb = DWORD(MemoryLayout<STARTUPINFOEXW>.size)
        startup.StartupInfo.dwFlags = DWORD(STARTF_USESTDHANDLES)
        startup.StartupInfo.hStdInput = input
        startup.StartupInfo.hStdOutput = output
        startup.StartupInfo.hStdError = errors ?? output
        startup.lpAttributeList = attributes
        var info = PROCESS_INFORMATION()
        var line = Array(command.line.utf16) + [0]
        let application = Array(command.application.utf16) + [0]
        let folder = Array(windowsPath(FileManager.default.temporaryDirectory).utf16) + [0]
        var block = environment.map(environmentBlock) ?? [0, 0]
        let flags = DWORD(CREATE_SUSPENDED) | DWORD(CREATE_NO_WINDOW) | DWORD(CREATE_UNICODE_ENVIRONMENT)
            | DWORD(EXTENDED_STARTUPINFO_PRESENT)
        let created = withUnsafeMutablePointer(to: &startup) { extended in
            extended.withMemoryRebound(to: STARTUPINFOW.self, capacity: 1) { startupInfo in
                block.withUnsafeMutableBytes { bytes in
                    CreateProcessW(application, &line, nil, nil, true, flags, environment == nil ? nil : bytes.baseAddress,
                                   folder, startupInfo, &info)
                }
            }
        }
        guard created, let process = info.hProcess, let thread = info.hThread else { return nil }
        return (process, thread)
    }

    static func environmentBlock(_ environment: [String: String]) -> [UInt16] {
        let entries = environment
            .filter { !$0.key.isEmpty && !$0.key.contains("=") && !$0.key.contains("\0") && !$0.value.contains("\0") }
            .sorted { $0.key.uppercased() < $1.key.uppercased() }
        var block: [UInt16] = []
        for (key, value) in entries { block += Array("\(key)=\(value)".utf16) + [0] }
        return block + (entries.isEmpty ? [0, 0] : [0])
    }

    static func systemDirectory() -> String {
        var buffer = [UInt16](repeating: 0, count: Int(MAX_PATH) + 1)
        let count = GetSystemDirectoryW(&buffer, DWORD(buffer.count))
        guard count > 0, Int(count) < buffer.count else { return "C:\\Windows\\System32" }
        return String(decoding: buffer.prefix(Int(count)), as: UTF16.self)
    }

    private static func windowsPath(_ url: URL) -> String { SignInConsole.windowsPath(url) }
}

private final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = Data()

    func set(_ data: Data) { lock.lock(); stored = data; lock.unlock() }
    var data: Data { lock.lock(); defer { lock.unlock() }; return stored }
}
#endif
