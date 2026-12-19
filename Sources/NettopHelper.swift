import Foundation
import Darwin

/// stdin is a lifetime pipe owned by PulseBar; stdout is the sampling PTY.
/// A separate process survives an app crash long enough to reap its nettop child.
func runNettopHelper() -> Int32 {
    guard isatty(STDOUT_FILENO) == 1 else {
        fputs("PulseBar nettop helper requires a PTY on stdout\n",stderr)
        return 1
    }
    return NettopHelper().run()
}

private final class NettopHelper {
    private let queue = DispatchQueue(label:"PulseBar.nettop-lifetime")
    private let completed = DispatchSemaphore(value:0)
    private var lifetime:DispatchSourceRead?
    private var childExit:DispatchSourceProcess?
    private var signals:[DispatchSourceSignal] = []
    private var child:pid_t = 0
    private var stopping = false,finished = false
    private var result:Int32 = 1

    func run() -> Int32 {
        // Dispatch receives these signals and follows the same cleanup path as EOF.
        for number in [SIGTERM,SIGINT,SIGHUP] { signal(number,SIG_IGN) }
        signal(SIGPIPE,SIG_IGN)
        let error = spawn()
        guard error == 0 else { fputs("PulseBar nettop launch: \(String(cString:strerror(error)))\n",stderr);return 1 }
        _ = fcntl(STDIN_FILENO,F_SETFL,fcntl(STDIN_FILENO,F_GETFL)|O_NONBLOCK)
        let input = DispatchSource.makeReadSource(fileDescriptor:STDIN_FILENO,queue:queue)
        input.setEventHandler { [self] in
            var bytes = [UInt8](repeating:0,count:64)
            let count = Darwin.read(STDIN_FILENO,&bytes,bytes.count)
            if count == 0 || (count < 0 && errno != EAGAIN && errno != EINTR) { stop() }
        }
        lifetime = input
        let exit = DispatchSource.makeProcessSource(identifier: child, eventMask: .exit, queue: queue)
        exit.setEventHandler { [self] in reap() }
        childExit = exit
        for number in [SIGTERM,SIGINT,SIGHUP] {
            let source = DispatchSource.makeSignalSource(signal:number,queue:queue)
            source.setEventHandler { [self] in stop() }
            signals.append(source)
        }
        queue.sync {
            input.resume(); exit.resume(); signals.forEach { $0.resume() }
            // Cover a child that exited before its dispatch source was registered.
            reap()
        }
        completed.wait()
        return result
    }

    private func spawn() -> Int32 {
        var actions:posix_spawn_file_actions_t?,attributes:posix_spawnattr_t?
        var error = posix_spawn_file_actions_init(&actions)
        guard error == 0 else { return error }
        defer { posix_spawn_file_actions_destroy(&actions) }
        error = posix_spawnattr_init(&attributes)
        guard error == 0 else { return error }
        defer { posix_spawnattr_destroy(&attributes) }
        // nettop polls stdin: give it the idle PTY, never the lifetime pipe's EOF.
        error = posix_spawn_file_actions_adddup2(&actions,STDOUT_FILENO,STDIN_FILENO)
        guard error == 0 else { return error }
        for descriptor in [STDOUT_FILENO,STDERR_FILENO] {
            error = posix_spawn_file_actions_addinherit_np(&actions,descriptor)
            guard error == 0 else { return error }
        }
        var defaults = sigset_t(),mask = sigset_t()
        sigemptyset(&defaults);sigemptyset(&mask)
        for number in [SIGTERM,SIGINT,SIGHUP,SIGPIPE] { sigaddset(&defaults,number) }
        error = posix_spawnattr_setsigdefault(&attributes,&defaults)
        guard error == 0 else { return error }
        error = posix_spawnattr_setsigmask(&attributes,&mask)
        guard error == 0 else { return error }
        error = posix_spawnattr_setflags(&attributes,Int16(POSIX_SPAWN_CLOEXEC_DEFAULT|POSIX_SPAWN_SETSIGDEF|POSIX_SPAWN_SETSIGMASK))
        guard error == 0 else { return error }
        let arguments = ["/usr/bin/nettop","-P","-L","0","-s","2","-x","-n","-J","bytes_in,bytes_out"]
        var argv = arguments.map { strdup($0) } + [nil]
        var environment = ProcessInfo.processInfo.environment.map { strdup($0.key+"="+$0.value) } + [nil]
        defer { argv.forEach {free($0)};environment.forEach {free($0)} }
        return argv.withUnsafeMutableBufferPointer { args in
            environment.withUnsafeMutableBufferPointer { env in
                posix_spawn(&child,"/usr/bin/nettop",&actions,&attributes,args.baseAddress!,env.baseAddress!)
            }
        }
    }

    private func stop() {
        guard !stopping && !finished else { return }
        stopping = true
        lifetime?.cancel();lifetime = nil
        reap()
        guard !finished else { return }
        Darwin.kill(child,SIGTERM)
        queue.asyncAfter(deadline:.now()+2) { [self] in
            reap()
            // This queue alone calls waitpid. Until reaped, the PID belongs to
            // our child, including if it becomes a zombie between these calls.
            if !finished { Darwin.kill(child,SIGKILL) }
        }
    }

    private func reap() {
        guard !finished else { return }
        var status:Int32 = 0
        let pid = waitpid(child,&status,WNOHANG)
        guard pid == child || (pid == -1 && errno == ECHILD) else { return }
        finished = true
        lifetime?.cancel();childExit?.cancel();signals.forEach {$0.cancel()}
        result = stopping ? 0 : (status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f))
        completed.signal()
    }
}
